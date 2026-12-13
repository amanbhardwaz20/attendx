begin;

-- 1. Store active semester (1..8) on profiles; enforce 1..8 across all semester tables.
alter table public.profiles
  add column if not exists semester_no int not null default 1;

update public.profiles set semester_no = 8 where semester_no > 8;
update public.profiles set semester_no = 1 where semester_no < 1;

do $$
declare
  tbl text;
  cname text;
begin
  for tbl in
    select unnest(array[
      'profiles',
      'semesters',
      'student_semesters',
      'student_subjects',
      'student_weekly_slots',
      'student_sessions',
      'student_events',
      'student_exam_periods'
    ])
  loop
    execute format('update public.%I set semester_no = 8 where semester_no > 8', tbl);
    execute format('update public.%I set semester_no = 1 where semester_no < 1', tbl);
    for cname in
      select c.conname
      from pg_constraint c
      join pg_class t on t.oid = c.conrelid
      join pg_namespace n on n.oid = t.relnamespace
      where n.nspname = 'public'
        and t.relname = tbl
        and c.contype = 'c'
        and pg_get_constraintdef(c.oid) ilike '%semester_no%'
    loop
      execute format('alter table public.%I drop constraint %I', tbl, cname);
    end loop;
  end loop;
end $$;

alter table public.profiles
  add constraint profiles_semester_no_check check(semester_no between 1 and 8);
alter table public.semesters
  add constraint semesters_semester_no_check check(semester_no is null or semester_no between 1 and 8);
alter table public.student_semesters
  add constraint student_semesters_semester_no_check check(semester_no between 1 and 8);
alter table public.student_subjects
  add constraint student_subjects_semester_no_check check(semester_no between 1 and 8);
alter table public.student_weekly_slots
  add constraint student_weekly_slots_semester_no_check check(semester_no between 1 and 8);
alter table public.student_sessions
  add constraint student_sessions_semester_no_check check(semester_no between 1 and 8);
alter table public.student_events
  add constraint student_events_semester_no_check check(semester_no between 1 and 8);
alter table public.student_exam_periods
  add constraint student_exam_periods_semester_no_check check(semester_no between 1 and 8);

-- 2. Capture initial semester_no (1..8) during student account registration.
create or replace function attendx.register_user() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  m jsonb := coalesce(new.raw_user_meta_data, '{}');
  branch_key uuid;
  group_key uuid;
  sem_no int;
begin
  if coalesce(new.raw_app_meta_data->>'attendx_student', 'false') <> 'true' then
    return new;
  end if;
  perform attendx.schedule_lock();
  branch_key := (m->>'branch_id')::uuid;
  group_key := (m->>'lab_group_id')::uuid;
  sem_no := coalesce(nullif(trim(m->>'semester_no'), '')::int, 1);
  if sem_no not between 1 and 8 then
    raise exception 'Choose a semester between 1 and 8';
  end if;
  if not exists(select 1 from public.branches where id = branch_key and active)
     or not exists(select 1 from public.lab_groups where id = group_key and active) then
    raise exception 'Choose an active branch and lab group';
  end if;
  insert into public.profiles(id, full_name, email, enrollment, branch_id, lab_group_id, semester_no, status)
  values(
    new.id,
    trim(m->>'full_name'),
    lower(new.email),
    upper(trim(m->>'enrollment')),
    branch_key,
    group_key,
    sem_no,
    'pending'
  );
  insert into public.registration_requests(student_id, status) values(new.id, 'pending');
  return new;
end $$;

-- 3. Update student_set_semester to validate 1..8 and persist active semester on profiles.
create or replace function public.student_set_semester(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  title_txt text := trim(coalesce(data->>'title', ''));
  start_day date := coalesce(nullif(data->>'starts_on', '')::date, attendx.college_day());
  end_day date := nullif(data->>'ends_on', '')::date;
  row_id uuid;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 8 then
    raise exception 'Choose a semester between 1 and 8';
  end if;
  if length(title_txt) = 0 then title_txt := 'Semester ' || sem_no::text; end if;
  if length(title_txt) > 80 or start_day is null or (end_day is not null and end_day < start_day) then
    raise exception 'Enter a semester start date and valid title';
  end if;
  insert into public.student_semesters(student_id, semester_no, title, starts_on, ends_on)
  values(uid, sem_no, title_txt, start_day, end_day)
  on conflict(student_id, semester_no) do update set
    title = excluded.title,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    updated_at = now()
  returning id into row_id;
  update public.profiles
  set semester_no = sem_no, updated_at = now()
  where id = uid;
  return row_id;
end $$;

-- 4. Enforce 1..8 across student planning RPCs and allow marking holidays with no reason/title.
create or replace function public.student_save_subject(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  sub_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  sub_name text := trim(coalesce(data->>'name', ''));
  sub_code text := upper(trim(coalesce(data->>'code', '')));
  kind_val public.session_kind := coalesce(nullif(data->>'teaching_kind', ''), 'lecture')::public.session_kind;
  enabled boolean := coalesce((data->>'active')::boolean, true);
  prof public.profiles;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  select * into prof from public.profiles where id = uid;
  if sem_no is null or sem_no not between 1 and 8 or length(sub_name) not between 1 and 120 or length(sub_code) not between 1 and 30 then
    raise exception 'Enter valid semester (1–8), subject name and code';
  end if;
  if exists(
    select 1 from public.subjects s
    where s.active and upper(trim(s.code)) = sub_code
      and (not exists(select 1 from public.subject_branches sb where sb.subject_id = s.id)
           or exists(select 1 from public.subject_branches sb where sb.subject_id = s.id and sb.branch_id = prof.branch_id))
  ) then
    raise exception 'This subject is managed by Admin and cannot be overridden';
  end if;
  insert into public.student_subjects(id, student_id, semester_no, name, code, teaching_kind, active)
  values(sub_id, uid, sem_no, sub_name, sub_code, kind_val, enabled)
  on conflict(id) do update set
    name = excluded.name,
    code = excluded.code,
    teaching_kind = excluded.teaching_kind,
    active = excluded.active
  where public.student_subjects.student_id = uid;
  if not found then
    raise exception 'Subject not accessible' using errcode = '42501';
  end if;
  return sub_id;
end $$;

create or replace function public.student_save_weekly_slot(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  slot_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  sub_id uuid := (data->>'student_subject_id')::uuid;
  wd int := (data->>'weekday')::int;
  kind_val public.session_kind := coalesce(nullif(data->>'kind', ''), 'lecture')::public.session_kind;
  st time := (data->>'start_time')::time;
  et time := (data->>'end_time')::time;
  loc text := coalesce(nullif(trim(data->>'location'), ''), 'Classroom');
  teach text := coalesce(trim(data->>'teacher'), '');
  s_on date := coalesce(nullif(data->>'starts_on', '')::date, attendx.college_day());
  e_on date := nullif(data->>'ends_on', '')::date;
  enabled boolean := coalesce((data->>'active')::boolean, true);
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 8 or wd is null or wd not between 1 and 6 then
    raise exception 'Choose Monday to Saturday for weekly timetable slots (Sundays are holidays)';
  end if;
  if st is null or et is null or et <= st or length(loc) not between 1 and 140 then
    raise exception 'Enter valid start and end times and a room';
  end if;
  if not exists(select 1 from public.student_subjects where id = sub_id and student_id = uid and semester_no = sem_no and active) then
    raise exception 'Choose one of your active subjects for this semester';
  end if;
  if enabled and exists(
    select 1 from public.student_weekly_slots w
    where w.student_id = uid and w.semester_no = sem_no and w.weekday = wd and w.active and w.id <> slot_id
      and w.start_time < et and st < w.end_time
  ) then
    raise exception 'This weekly class overlaps another class on that day';
  end if;
  insert into public.student_weekly_slots(
    id, student_id, semester_no, student_subject_id, weekday, kind, start_time, end_time,
    location, teacher, starts_on, ends_on, active
  )
  values(slot_id, uid, sem_no, sub_id, wd, kind_val, st, et, loc, teach, s_on, e_on, enabled)
  on conflict(id) do update set
    student_subject_id = excluded.student_subject_id,
    weekday = excluded.weekday,
    kind = excluded.kind,
    start_time = excluded.start_time,
    end_time = excluded.end_time,
    location = excluded.location,
    teacher = excluded.teacher,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    active = excluded.active,
    updated_at = now()
  where public.student_weekly_slots.student_id = uid;
  delete from public.student_sessions
  where weekly_slot_id = slot_id and student_id = uid and attendance_status is null and local_date > attendx.college_day();
  if enabled then
    perform attendx.fill_student_slot(slot_id);
  end if;
  return slot_id;
end $$;

create or replace function public.student_save_session(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  sess_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  sub_id uuid := (data->>'student_subject_id')::uuid;
  day date := nullif(data->>'local_date', '')::date;
  kind_val public.session_kind := coalesce(nullif(data->>'kind', ''), 'lecture')::public.session_kind;
  st time := (data->>'start_time')::time;
  et time := (data->>'end_time')::time;
  loc text := coalesce(nullif(trim(data->>'location'), ''), 'Classroom');
  teach text := coalesce(trim(data->>'teacher'), '');
  cfg public.app_settings;
  block_reason text;
  s_ts timestamptz;
  e_ts timestamptz;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 8 or day is null or st is null or et is null or et <= st then
    raise exception 'Enter a valid date and class timing';
  end if;
  if not exists(select 1 from public.student_subjects where id = sub_id and student_id = uid and semester_no = sem_no and active) then
    raise exception 'Choose one of your active subjects for this semester';
  end if;
  block_reason := attendx.student_date_blocked(uid, sem_no, day);
  if block_reason in ('sunday', 'festival', 'holiday', 'event', 'exam', 'after_semester_end', 'outside_semester') then
    raise exception 'Classes cannot be added on Sundays, holidays, events, exams, or outside semester dates';
  end if;
  select * into cfg from public.app_settings;
  s_ts := (day + st) at time zone cfg.timezone;
  e_ts := (day + et) at time zone cfg.timezone;
  if exists(
    select 1 from public.session_roster r
    join public.class_sessions cs on cs.id = r.session_id
    where r.student_id = uid and cs.local_date = day and cs.state <> 'cancelled'
      and cs.removed_at is null and cs.starts_at < e_ts and s_ts < cs.ends_at
  ) then
    raise exception 'Admin already scheduled an official class at this time; Admin changes are final';
  end if;
  insert into public.student_sessions(
    id, student_id, semester_no, student_subject_id, kind, local_date, start_time, end_time, location, teacher
  )
  values(sess_id, uid, sem_no, sub_id, kind_val, day, st, et, loc, teach)
  on conflict(id) do update set
    student_subject_id = excluded.student_subject_id,
    kind = excluded.kind,
    local_date = excluded.local_date,
    start_time = excluded.start_time,
    end_time = excluded.end_time,
    location = excluded.location,
    teacher = excluded.teacher
  where public.student_sessions.student_id = uid;
  return sess_id;
end $$;

create or replace function public.student_save_event(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  ev_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  ev_day date := nullif(data->>'event_date', '')::date;
  ev_kind text := coalesce(nullif(trim(data->>'kind'), ''), 'holiday');
  title_txt text := trim(coalesce(data->>'title', ''));
  ev_desc text := coalesce(trim(data->>'description'), '');
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if length(title_txt) = 0 then
    title_txt := case when ev_kind = 'event' then 'Event' else 'Holiday' end;
  end if;
  if sem_no is null or sem_no not between 1 and 8 or ev_day is null or length(title_txt) not between 2 and 120 or ev_kind not in ('holiday', 'event') then
    raise exception 'Enter a valid holiday date';
  end if;
  insert into public.student_events(id, student_id, semester_no, title, event_date, kind, description, active)
  values(ev_id, uid, sem_no, title_txt, ev_day, ev_kind, ev_desc, true)
  on conflict(id) do update set
    title = excluded.title,
    event_date = excluded.event_date,
    kind = excluded.kind,
    description = excluded.description,
    active = true
  where public.student_events.student_id = uid;
  return ev_id;
end $$;

create or replace function public.admin_holiday(data jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  holiday_key uuid := gen_random_uuid();
  day date := (data->>'event_date')::date;
  branches uuid[] := attendx.strings(data, 'branches');
  groups uuid[] := attendx.strings(data, 'lab_groups');
  all_students boolean := coalesce((data->>'college_wide')::boolean, false);
  kind text := coalesce(nullif(trim(data->>'event_kind'), ''), 'holiday');
  label text := trim(coalesce(data->>'title', ''));
  cfg public.app_settings;
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  select * into cfg from public.app_settings;
  if kind not in ('holiday', 'festival', 'event') then
    raise exception 'Choose a valid holiday category';
  end if;
  if length(label) = 0 then
    label := case when kind = 'event' then 'Event' else 'Holiday' end;
  end if;
  if day is null or day < (now() at time zone cfg.timezone)::date or length(label) not between 2 and 120
     or (not all_students and cardinality(branches) + cardinality(groups) = 0)
     or not attendx.scope_valid(branches, groups) then
    raise exception 'Choose today or a future date and an active audience';
  end if;
  insert into public.college_events(id, title, event_date, description, college_wide, event_kind)
  values(holiday_key, label, day, coalesce(data->>'description', ''), all_students, kind);
  insert into public.event_branches select holiday_key, unnest(branches);
  insert into public.event_lab_groups select holiday_key, unnest(groups);
  update public.session_roster r
  set exclusion = 'holiday'
  from public.class_sessions s
  where r.session_id = s.id and s.local_date = day and s.state = 'scheduled' and r.exclusion is null
    and attendx.event_matches(holiday_key, r.branch_id, r.lab_group_id);
  insert into public.notifications(student_id, category, title, body)
  select p.id, 'holiday', label, day::text
  from public.profiles p
  where p.role = 'student' and p.status = 'approved' and attendx.event_matches(holiday_key, p.branch_id, p.lab_group_id);
  return holiday_key;
end $$;

create or replace function public.student_save_exam_period(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  p_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  title_txt text := trim(coalesce(data->>'title', ''));
  kind_val text := coalesce(nullif(trim(data->>'exam_kind'), ''), 'other');
  s_on date := nullif(data->>'starts_on', '')::date;
  e_on date := nullif(data->>'ends_on', '')::date;
  det text := coalesce(trim(data->>'details'), '');
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 8 or length(title_txt) not between 2 and 120
     or kind_val not in ('mid_sem', 'end_sem', 'other') or s_on is null or e_on is null or e_on < s_on or e_on - s_on > 90 then
    raise exception 'Enter a valid exam title and date range (up to 90 days)';
  end if;
  insert into public.student_exam_periods(id, student_id, semester_no, title, exam_kind, starts_on, ends_on, details, active)
  values(p_id, uid, sem_no, title_txt, kind_val, s_on, e_on, det, true)
  on conflict(id) do update set
    title = excluded.title,
    exam_kind = excluded.exam_kind,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    details = excluded.details,
    active = true
  where public.student_exam_periods.student_id = uid;
  return p_id;
end $$;

create or replace function public.student_workspace_overview(p_semester_no int default 1, p_today date default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  cfg public.app_settings;
  prof public.profiles;
  today_d date := coalesce(p_today, attendx.college_day());
  sem_no int;
  sem_info jsonb;
  sem_start date;
  sem_end date;
  official_term_id uuid;
  w_slot_id uuid;
  del_row jsonb;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  select * into cfg from public.app_settings;
  select * into prof from public.profiles where id = uid;
  sem_no := coalesce(p_semester_no, prof.semester_no, 1);
  if sem_no not between 1 and 8 then
    raise exception 'Choose a semester between 1 and 8';
  end if;

  for w_slot_id in
    select id from public.student_weekly_slots
    where student_id = uid and semester_no = sem_no and active
  loop
    perform attendx.fill_student_slot(w_slot_id);
  end loop;

  sem_info := attendx.student_effective_semester(uid, sem_no);
  sem_start := (sem_info->>'starts_on')::date;
  sem_end := (sem_info->>'effective_end_on')::date;
  official_term_id := nullif(sem_info->>'official_semester_id', '')::uuid;

  select to_jsonb(d) into del_row
  from public.account_deletion_requests d
  where d.student_id = uid and d.status = 'pending'
  order by d.created_at desc
  limit 1;

  return (
    with admin_sessions_raw as (
      select
        h.session_id as id,
        'admin'::text as source,
        true as locked,
        h.subject_id,
        h.subject_name,
        h.subject_code,
        h.kind,
        h.local_date,
        to_char(h.starts_at at time zone cfg.timezone, 'HH24:MI') as start_time,
        to_char(h.ends_at at time zone cfg.timezone, 'HH24:MI') as end_time,
        h.starts_at,
        h.ends_at,
        h.location,
        h.teacher,
        h.state,
        case
          when h.state = 'cancelled' then 'cancelled'::public.attendance_state
          when attendx.holiday(h.local_date, prof.branch_id, prof.lab_group_id) then 'holiday'::public.attendance_state
          when attendx.student_date_blocked(uid, sem_no, h.local_date) in ('sunday','festival','holiday','event','exam') then
            case
              when attendx.student_date_blocked(uid, sem_no, h.local_date) = 'exam' then h.attendance_status
              else 'holiday'::public.attendance_state
            end
          else h.attendance_status
        end as effective_status,
        (
          h.counted
          and attendx.student_date_blocked(uid, sem_no, h.local_date) is null
        ) as counted,
        h.can_mark and attendx.student_date_blocked(uid, sem_no, h.local_date) is null as can_mark,
        h.exam_excluded or attendx.student_date_blocked(uid, sem_no, h.local_date) = 'exam' as exam_excluded,
        attendx.student_date_blocked(uid, sem_no, h.local_date) as block_reason,
        h.recorded_at,
        h.branches,
        h.lab_groups
      from public.attendance_history h
      where h.student_id = uid
        and (
          (official_term_id is not null and h.semester_id = official_term_id and h.local_date <= coalesce(sem_end, h.local_date))
          or (
            official_term_id is null
            and sem_start is not null
            and h.local_date between sem_start and coalesce(sem_end, today_d + 60)
          )
          or (sem_start is null and h.semester_id is null and sem_no = 1)
        )
    ),
    personal_sessions_raw as (
      select
        ss.id,
        'student'::text as source,
        false as locked,
        ss.student_subject_id as subject_id,
        sub.name as subject_name,
        sub.code as subject_code,
        ss.kind,
        ss.local_date,
        to_char(ss.start_time, 'HH24:MI') as start_time,
        to_char(ss.end_time, 'HH24:MI') as end_time,
        (ss.local_date + ss.start_time) at time zone cfg.timezone as starts_at,
        (ss.local_date + ss.end_time) at time zone cfg.timezone as ends_at,
        ss.location,
        ss.teacher,
        ss.state,
        case
          when ss.state = 'cancelled' then 'cancelled'::public.attendance_state
          when blk.reason in ('sunday', 'festival', 'holiday', 'event') then 'holiday'::public.attendance_state
          else coalesce(ss.attendance_status, 'pending'::public.attendance_state)
        end as effective_status,
        (
          ss.state <> 'cancelled'
          and blk.reason is null
          and ss.attendance_status in ('present', 'absent')
          and not exists(
            select 1 from admin_sessions_raw a
            where a.local_date = ss.local_date
              and a.state <> 'cancelled'
              and a.starts_at < ((ss.local_date + ss.end_time) at time zone cfg.timezone)
              and ((ss.local_date + ss.start_time) at time zone cfg.timezone) < a.ends_at
          )
        ) as counted,
        (
          ss.state <> 'cancelled'
          and blk.reason is null
          and ss.local_date <= today_d
        ) as can_mark,
        blk.reason = 'exam' as exam_excluded,
        blk.reason as block_reason,
        ss.recorded_at,
        ''::text as branches,
        ''::text as lab_groups
      from public.student_sessions ss
      join public.student_subjects sub on sub.id = ss.student_subject_id
      cross join lateral (select attendx.student_date_blocked(uid, sem_no, ss.local_date) as reason) blk
      where ss.student_id = uid
        and ss.semester_no = sem_no
        and sub.active
        and (sem_start is null or ss.local_date >= sem_start)
        and (sem_end is null or ss.local_date <= sem_end)
        and not exists(
          select 1 from admin_sessions_raw a
          where a.local_date = ss.local_date
            and a.state <> 'cancelled'
            and a.starts_at < ((ss.local_date + ss.end_time) at time zone cfg.timezone)
            and ((ss.local_date + ss.start_time) at time zone cfg.timezone) < a.ends_at
        )
    ),
    combined_sessions as (
      select * from admin_sessions_raw
      union all
      select * from personal_sessions_raw
    ),
    counted_rows as (
      select * from combined_sessions where counted
    ),
    subject_totals as (
      select
        upper(trim(subject_code)) as subject_code,
        max(subject_name) as name,
        bool_or(locked) as locked,
        count(*) as total,
        count(*) filter(where effective_status = 'present') as attended,
        count(*) filter(where effective_status = 'absent') as missed
      from counted_rows
      group by upper(trim(subject_code))
    ),
    admin_subject_catalog as (
      select s.id, s.name, s.code, s.teaching_kind::text as teaching_kind, s.is_lab, 'admin'::text as source, true as locked
      from public.subjects s
      where s.active
        and (
          not exists(select 1 from public.subject_branches sb where sb.subject_id = s.id)
          or exists(select 1 from public.subject_branches sb where sb.subject_id = s.id and sb.branch_id = prof.branch_id)
        )
        and (
          official_term_id is null
          or not exists(select 1 from public.semester_subjects sm where sm.semester_id = official_term_id)
          or exists(select 1 from public.semester_subjects sm where sm.semester_id = official_term_id and sm.subject_id = s.id)
        )
    ),
    merged_subjects as (
      select a.id, a.name, a.code, a.teaching_kind, a.is_lab, a.source, a.locked,
        coalesce(st.total, 0) as total, coalesce(st.attended, 0) as attended, coalesce(st.missed, 0) as missed
      from admin_subject_catalog a
      left join subject_totals st on st.subject_code = upper(trim(a.code))
      union all
      select ss.id, ss.name, ss.code, ss.teaching_kind::text as teaching_kind,
        (ss.teaching_kind = 'lab') as is_lab, 'student'::text as source, false as locked,
        coalesce(st.total, 0) as total, coalesce(st.attended, 0) as attended, coalesce(st.missed, 0) as missed
      from public.student_subjects ss
      left join subject_totals st on st.subject_code = upper(trim(ss.code))
      where ss.student_id = uid and ss.semester_no = sem_no and ss.active
        and not exists(select 1 from admin_subject_catalog a where upper(trim(a.code)) = upper(trim(ss.code)))
    )
    select jsonb_build_object(
      'semester', sem_info,
      'semesters', coalesce((
        select jsonb_agg(attendx.student_effective_semester(uid, n) order by n)
        from generate_series(1, 8) n
      ), '[]'::jsonb),
      'summary', jsonb_build_object(
        'total', (select count(*) from counted_rows),
        'attended', (select count(*) from counted_rows where effective_status = 'present'),
        'missed', (select count(*) from counted_rows where effective_status = 'absent'),
        'threshold_bps', cfg.threshold_bps,
        'subjects', coalesce((select jsonb_agg(to_jsonb(ms) order by ms.locked desc, ms.name) from merged_subjects ms), '[]'::jsonb)
      ),
      'subjects', coalesce((select jsonb_agg(to_jsonb(ms) order by ms.locked desc, ms.name) from merged_subjects ms), '[]'::jsonb),
      'sessions', coalesce((
        select jsonb_agg(to_jsonb(cs) order by cs.local_date, cs.start_time, cs.id)
        from combined_sessions cs
        where cs.local_date between least(coalesce(sem_start, today_d - 180), today_d - 45) and today_d + 60
      ), '[]'::jsonb),
      'weekly_slots', coalesce((
        select jsonb_agg(
          to_jsonb(ws) || jsonb_build_object('subject_name', sub.name, 'subject_code', sub.code, 'locked', false, 'source', 'student')
          order by ws.weekday, ws.start_time
        )
        from public.student_weekly_slots ws
        join public.student_subjects sub on sub.id = ws.student_subject_id
        where ws.student_id = uid and ws.semester_no = sem_no and ws.active
      ), '[]'::jsonb),
      'official_holidays', coalesce((
        select jsonb_agg(to_jsonb(oh) order by oh.holiday_date)
        from public.official_holidays oh
        where oh.active
      ), '[]'::jsonb),
      'college_events', coalesce((
        select jsonb_agg(to_jsonb(e) || jsonb_build_object('locked', true, 'source', 'admin') order by e.event_date)
        from public.college_events e
        where e.event_date >= least(coalesce(sem_start, today_d - 180), today_d - 45) and attendx.has_event(e.id)
      ), '[]'::jsonb),
      'student_events', coalesce((
        select jsonb_agg(to_jsonb(se) || jsonb_build_object('locked', false, 'source', 'student') order by se.event_date)
        from public.student_events se
        where se.student_id = uid and se.semester_no = sem_no and se.active
      ), '[]'::jsonb),
      'admin_exams', coalesce((
        select jsonb_agg(
          to_jsonb(ep) || jsonb_build_object(
            'locked', true,
            'source', 'admin',
            'papers', coalesce((
              select jsonb_agg(
                to_jsonb(p) || jsonb_build_object('subject_name', s.name, 'subject_code', s.code)
                order by p.exam_date, p.starts_at nulls last
              )
              from public.exam_papers p join public.subjects s on s.id = p.subject_id
              where p.period_id = ep.id and attendx.exam_subject_visible(p.subject_id, p.branch_id, p.lab_group_id)
            ), '[]'::jsonb)
          ) order by ep.starts_on
        )
        from public.exam_periods ep
        where ep.active
          and (official_term_id is null or ep.semester_id is null or ep.semester_id = official_term_id)
      ), '[]'::jsonb),
      'student_exams', coalesce((
        select jsonb_agg(
          to_jsonb(sp) || jsonb_build_object(
            'locked', false,
            'source', 'student',
            'papers', coalesce((
              select jsonb_agg(to_jsonb(pp) order by pp.exam_date, pp.starts_at nulls last)
              from public.student_exam_papers pp where pp.period_id = sp.id
            ), '[]'::jsonb)
          ) order by sp.starts_on
        )
        from public.student_exam_periods sp
        where sp.student_id = uid and sp.semester_no = sem_no and sp.active
      ), '[]'::jsonb),
      'notifications', coalesce((
        select jsonb_agg(to_jsonb(n) order by n.created_at desc) from (
          select n.* from public.notifications n
          where n.student_id = uid and n.category in ('notice', 'timetable', 'registration')
          order by n.created_at desc limit 5
        ) n
      ), '[]'::jsonb),
      'unread', (
        select count(*) from public.notifications n
        where n.student_id = uid and n.category in ('notice', 'timetable', 'registration') and n.read_at is null
      ),
      'deletion_request', del_row
    )
  );
end $$;

revoke all on function public.student_workspace_overview(int, date) from public, anon, authenticated;
grant execute on function public.student_workspace_overview(int, date) to authenticated;

notify pgrst, 'reload schema';

commit;

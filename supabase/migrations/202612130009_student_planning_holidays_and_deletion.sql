begin;

-- 1. Official 2026 Gujarat GAD & Central Government DoPT festival holidays + Sunday exclusion + campus events.
create table public.official_holidays (
  id uuid primary key default gen_random_uuid(),
  title text not null check(length(trim(title)) between 2 and 120),
  holiday_date date not null,
  authority text not null default 'gujarat_central'
    check(authority in ('gujarat_gad', 'central_dopt', 'gujarat_central', 'institute')),
  description text not null default '' check(length(description) <= 500),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique(holiday_date, title)
);
create index official_holidays_active_date on public.official_holidays(holiday_date) where active;

alter table public.official_holidays enable row level security;
revoke all on public.official_holidays from public, anon, authenticated;
grant select on public.official_holidays to authenticated;
create policy official_holidays_read on public.official_holidays
  for select to authenticated using (true);
create trigger audit_row after insert or update or delete on public.official_holidays
  for each row execute function attendx.audit();

insert into public.official_holidays(holiday_date, title, authority, description) values
  ('2026-01-14', 'Makar Sankranti (Uttarayan)', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-01-26', 'Republic Day', 'gujarat_central', 'National public holiday (Gujarat GAD & Central DoPT)'),
  ('2026-03-04', 'Holi (2nd Day / Dhuleti)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-03-19', 'Chetichand', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-03-21', 'Eid-ul-Fitr (Ramjan-Eid)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-03-26', 'Shree Ram Navami', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-03-31', 'Mahavir Janma Kalyanak', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-04-03', 'Good Friday', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-04-14', 'Dr. B. R. Ambedkar Jayanti', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-05-01', 'Buddha Purnima', 'central_dopt', 'Central Government gazetted holiday'),
  ('2026-05-27', 'Eid-ul-Adha (Bakri-Eid)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-06-26', 'Muharram (Ashoora)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-08-15', 'Independence Day / Parsi New Year', 'gujarat_central', 'National public holiday (Gujarat GAD & Central DoPT)'),
  ('2026-08-26', 'Eid-e-Meeladunnabi', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-08-28', 'Raksha Bandhan', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-09-04', 'Janmashtami (Shravan Vad-8)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-09-15', 'Samvatsari', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-10-02', 'Mahatma Gandhi Jayanti', 'gujarat_central', 'National public holiday (Gujarat GAD & Central DoPT)'),
  ('2026-10-20', 'Dussehra (Vijayadashami)', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-10-31', 'Sardar Vallabhbhai Patel Jayanti', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-11-08', 'Diwali', 'central_dopt', 'Central Government gazetted holiday'),
  ('2026-11-10', 'Vikram Samvat New Year Day', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-11-11', 'Bhai Bij', 'gujarat_gad', 'Gujarat Government public holiday'),
  ('2026-11-24', 'Guru Nanak Jayanti', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday'),
  ('2026-12-25', 'Christmas', 'gujarat_central', 'Gujarat GAD & Central DoPT holiday')
on conflict(holiday_date, title) do nothing;

alter table public.college_events
  add column if not exists event_kind text not null default 'holiday'
  check(event_kind in ('holiday', 'festival', 'event'));

-- 2. Extend semesters & exam_periods with semester number (1..10) and exam kind (mid_sem / end_sem / other).
alter table public.semesters
  add column if not exists semester_no int check(semester_no is null or semester_no between 1 and 10);

alter table public.exam_periods
  add column if not exists exam_kind text not null default 'other'
  check(exam_kind in ('mid_sem', 'end_sem', 'other'));

-- 3. Add 48-hour auto-approve timestamp to account deletion requests.
alter table public.account_deletion_requests
  add column if not exists scheduled_delete_at timestamptz;

update public.account_deletion_requests
set scheduled_delete_at = created_at + interval '48 hours'
where scheduled_delete_at is null;

alter table public.account_deletion_requests
  alter column scheduled_delete_at set default (clock_timestamp() + interval '48 hours'),
  alter column scheduled_delete_at set not null;

-- 4. Per-student isolated workspace tables (Semesters 1..10, Subjects, Weekly Slots, Sessions, Events, Exams).
create table public.student_semesters (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  title text not null check(length(trim(title)) between 1 and 80),
  starts_on date not null,
  ends_on date check(ends_on is null or ends_on >= starts_on),
  official_semester_id uuid references public.semesters on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(student_id, semester_no)
);

create table public.student_subjects (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  name text not null check(length(trim(name)) between 1 and 120),
  code text not null check(length(trim(code)) between 1 and 30),
  teaching_kind public.session_kind not null default 'lecture',
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index student_subjects_active_code
  on public.student_subjects(student_id, semester_no, upper(trim(code)))
  where active;

create table public.student_weekly_slots (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  student_subject_id uuid not null references public.student_subjects on delete cascade,
  weekday int not null check(weekday between 1 and 6),
  kind public.session_kind not null default 'lecture',
  start_time time not null,
  end_time time not null check(end_time > start_time),
  location text not null default 'Classroom' check(length(trim(location)) between 1 and 140),
  teacher text not null default '' check(length(teacher) <= 120),
  starts_on date not null,
  ends_on date check(ends_on is null or ends_on >= starts_on),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index student_weekly_slots_scope on public.student_weekly_slots(student_id, semester_no, weekday) where active;

create table public.student_sessions (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  student_subject_id uuid not null references public.student_subjects on delete cascade,
  weekly_slot_id uuid references public.student_weekly_slots on delete set null,
  kind public.session_kind not null default 'lecture',
  local_date date not null,
  start_time time not null,
  end_time time not null check(end_time > start_time),
  location text not null default 'Classroom' check(length(trim(location)) between 1 and 140),
  teacher text not null default '' check(length(teacher) <= 120),
  state public.session_state not null default 'scheduled' check(state in ('scheduled', 'cancelled')),
  cancellation_reason text check(cancellation_reason is null or length(cancellation_reason) <= 300),
  attendance_status public.attendance_state check(attendance_status is null or attendance_status in ('present', 'absent')),
  recorded_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index student_sessions_weekly_date
  on public.student_sessions(student_id, weekly_slot_id, local_date)
  where weekly_slot_id is not null;
create index student_sessions_lookup
  on public.student_sessions(student_id, semester_no, local_date, start_time);

create table public.student_events (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  title text not null check(length(trim(title)) between 2 and 120),
  event_date date not null,
  kind text not null default 'holiday' check(kind in ('holiday', 'event')),
  description text not null default '' check(length(description) <= 500),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index student_events_date on public.student_events(student_id, event_date) where active;

create table public.student_exam_periods (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  semester_no int not null check(semester_no between 1 and 10),
  title text not null check(length(trim(title)) between 2 and 120),
  exam_kind text not null default 'other' check(exam_kind in ('mid_sem', 'end_sem', 'other')),
  starts_on date not null,
  ends_on date not null check(ends_on >= starts_on and ends_on - starts_on <= 90),
  details text not null default '' check(length(details) <= 1000),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index student_exam_periods_scope on public.student_exam_periods(student_id, semester_no, starts_on) where active;

create table public.student_exam_papers (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles on delete cascade,
  period_id uuid not null references public.student_exam_periods on delete cascade,
  subject_code text not null default '' check(length(subject_code) <= 30),
  subject_name text not null check(length(trim(subject_name)) between 1 and 120),
  exam_date date not null,
  starts_at time,
  ends_at time,
  location text not null default '' check(length(location) <= 120),
  created_at timestamptz not null default now(),
  check(starts_at is null or ends_at is null or ends_at > starts_at)
);
create index student_exam_papers_date on public.student_exam_papers(student_id, exam_date);

do $$
declare tbl text;
begin
  foreach tbl in array array[
    'student_semesters', 'student_subjects', 'student_weekly_slots',
    'student_sessions', 'student_events', 'student_exam_periods', 'student_exam_papers'
  ] loop
    execute format('alter table public.%I enable row level security', tbl);
    execute format('revoke all on public.%I from public, anon, authenticated', tbl);
    execute format('grant select on public.%I to authenticated', tbl);
    execute format('create policy own_read on public.%I for select to authenticated using (student_id = (select auth.uid()))', tbl);
  end loop;
end $$;

-- 5. Holiday, Sunday, and Official Schedule helpers.
create or replace function attendx.holiday(day date, branch_key uuid, lab_key uuid)
returns boolean language sql stable set search_path='' as $$
  select day is not null and (
    extract(isodow from day) = 7
    or exists(select 1 from public.official_holidays h where h.holiday_date = day and h.active)
    or exists(select 1 from public.college_events e where e.event_date = day and attendx.event_matches(e.id, branch_key, lab_key))
  )
$$;

create or replace function attendx.admin_semester_cutoff(term_key uuid)
returns date language sql stable security definer set search_path='' as $$
  with term as (select * from public.semesters where id = term_key),
  end_sem as (
    select min(coalesce(
      (select min(ep.exam_date) from public.exam_papers ep where ep.period_id = p.id),
      p.starts_on
    )) as first_exam
    from public.exam_periods p
    join term t on true
    where p.active
      and p.exam_kind = 'end_sem'
      and (p.semester_id = t.id or p.starts_on between t.starts_on and t.ends_on)
  )
  select case
    when t.id is null then null
    when e.first_exam is not null then greatest(t.starts_on, least(t.ends_on, (e.first_exam - 1)::date))
    else t.ends_on
  end
  from term t cross join end_sem e
$$;

create or replace function attendx.fill_weekly_slot(slot_key uuid, strict_errors boolean default true)
returns void language plpgsql security definer set search_path='' as $$
declare
  slot public.weekly_slots;
  instance_day date;
  instance uuid;
  issue text;
  now_day date := attendx.college_day();
  cfg public.app_settings;
begin
  select * into slot from public.weekly_slots where id = slot_key and active;
  if not found then return; end if;
  select * into cfg from public.app_settings;
  for instance_day in
    select now_day + n
    from generate_series(0, 42) n
    where (now_day + n) >= slot.starts_on
      and (slot.ends_on is null or (now_day + n) <= slot.ends_on)
      and not exists(
        select 1 from public.semesters t
        where slot.starts_on between t.starts_on and t.ends_on
          and (t.closed_at is not null or (now_day + n) > attendx.admin_semester_cutoff(t.id))
      )
      and extract(isodow from now_day + n) = extract(isodow from slot.starts_on)
  loop
    if extract(isodow from instance_day) = 7
       or exists(select 1 from public.official_holidays h where h.holiday_date = instance_day and h.active)
       or attendx.exam_attendance_paused(instance_day, false)
       or ((instance_day + (slot.payload->>'start_time')::time) at time zone cfg.timezone) - make_interval(mins => cfg.mark_before) <= now()
       or exists(select 1 from attendx.weekly_skips sk where sk.slot_id = slot_key and sk.day = instance_day)
       or exists(select 1 from public.class_sessions c where c.weekly_slot_id = slot_key and c.local_date = instance_day)
    then continue; end if;
    begin
      instance := attendx.save_class(slot.payload || jsonb_build_object('local_date', instance_day), false);
      update public.class_sessions set weekly_slot_id = slot_key where id = instance;
    exception when others then
      if strict_errors then raise; end if;
      issue := coalesce(issue, left(instance_day::text || ' · ' || sqlerrm, 300));
    end;
  end loop;
  update public.weekly_slots set last_error = issue where id = slot_key and last_error is distinct from issue;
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
    raise exception 'Choose a valid event category';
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
  select p.id, 'holiday', label, day::text || ' · ' || coalesce(data->>'description', '')
  from public.profiles p
  where p.role = 'student' and p.status = 'approved' and attendx.event_matches(holiday_key, p.branch_id, p.lab_group_id);
  return holiday_key;
end $$;

create or replace function public.admin_official_holiday(data jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  h_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  h_title text := trim(coalesce(data->>'title', ''));
  h_day date := nullif(data->>'holiday_date', '')::date;
  h_auth text := coalesce(nullif(trim(data->>'authority'), ''), 'gujarat_central');
  h_desc text := coalesce(trim(data->>'description'), '');
  h_active boolean := coalesce((data->>'active')::boolean, true);
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  if h_day is null or length(h_title) not between 2 and 120 or h_auth not in ('gujarat_gad', 'central_dopt', 'gujarat_central', 'institute') then
    raise exception 'Enter a valid official holiday date and title';
  end if;
  insert into public.official_holidays(id, title, holiday_date, authority, description, active)
  values(h_id, h_title, h_day, h_auth, h_desc, h_active)
  on conflict(id) do update set
    title = excluded.title,
    holiday_date = excluded.holiday_date,
    authority = excluded.authority,
    description = excluded.description,
    active = excluded.active;
  update public.session_roster r
  set exclusion = attendx.exclusion_for(s.id, s.local_date, r.branch_id, r.lab_group_id)
  from public.class_sessions s
  where s.id = r.session_id and s.local_date = h_day and s.state = 'scheduled'
    and r.exclusion is distinct from attendx.exclusion_for(s.id, s.local_date, r.branch_id, r.lab_group_id);
  return h_id;
end $$;

create or replace function public.admin_exam_period(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  period_id uuid := coalesce((data->>'id')::uuid, gen_random_uuid());
  existing public.exam_periods;
  first_day date := (data->>'starts_on')::date;
  last_day date := (data->>'ends_on')::date;
  caption text := trim(data->>'title');
  notes text := coalesce(trim(data->>'details'), '');
  enabled boolean := coalesce((data->>'active')::boolean, true);
  kind text := coalesce(nullif(trim(data->>'exam_kind'), ''), 'other');
  term_id uuid := nullif(data->>'semester_id', '')::uuid;
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  if kind not in ('mid_sem', 'end_sem', 'other') then
    raise exception 'Choose a valid exam type';
  end if;
  select * into existing from public.exam_periods where id = period_id for update;
  if existing.id is not null and existing.ends_on < attendx.college_day() then
    raise exception 'Past exam periods cannot be changed';
  end if;
  if existing.id is not null and existing.starts_on < attendx.college_day()
     and (first_day is distinct from existing.starts_on or enabled is distinct from existing.active) then
    raise exception 'For an exam period underway, keep the start date and status and adjust its end date';
  end if;
  if first_day is null or last_day is null or last_day < attendx.college_day()
     or (first_day < attendx.college_day() and existing.id is null)
     or (first_day < attendx.college_day() and first_day is distinct from existing.starts_on)
     or last_day < first_day or last_day - first_day > 90
     or coalesce(length(caption), 0) not between 1 and 120 or length(notes) > 2000 then
    raise exception 'Choose today or a future date range and enter an exam title';
  end if;
  if term_id is not null and not exists(
    select 1 from public.semesters t
    where t.id = term_id and first_day >= t.starts_on and last_day <= t.ends_on and t.closed_at is null
  ) then
    raise exception 'Keep exam dates within the selected semester';
  end if;
  if existing.id is not null and exists(
    select 1 from public.exam_papers p
    where p.period_id = existing.id and p.exam_date not between first_day and last_day
  ) then
    raise exception 'Keep the exam period wide enough to include its subject papers';
  end if;
  if enabled and exists(
    select 1 from public.exam_periods e where e.active and e.id <> period_id
      and daterange(e.starts_on, e.ends_on, '[]') && daterange(first_day, last_day, '[]')
  ) then
    raise exception 'This overlaps another exam period. Edit that period or choose different dates';
  end if;
  insert into public.exam_periods(id, title, starts_on, ends_on, details, active, exam_kind, semester_id)
  values(period_id, caption, first_day, last_day, notes, enabled, kind, term_id)
  on conflict(id) do update set
    title = excluded.title,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    details = excluded.details,
    active = excluded.active,
    exam_kind = excluded.exam_kind,
    semester_id = coalesce(excluded.semester_id, public.exam_periods.semester_id),
    updated_at = now();
  return period_id;
end $$;

create or replace function public.admin_save_semester(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  key uuid := coalesce((data->>'id')::uuid, gen_random_uuid());
  previous public.semesters;
  first_day date := (data->>'starts_on')::date;
  last_day date := (data->>'ends_on')::date;
  sem_no int := nullif(data->>'semester_no', '')::int;
  selected uuid[] := attendx.strings(data, 'subjects');
  plan uuid;
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  if sem_no is not null and sem_no not between 1 and 10 then
    raise exception 'Semester number must be between 1 and 10';
  end if;
  select * into previous from public.semesters where id = key for update;
  if previous.closed_at is not null then raise exception 'This semester is already finalized'; end if;
  if first_day is null or last_day is null or last_day < first_day or last_day - first_day > 366
     or coalesce(length(trim(data->>'title')), 0) not between 1 and 120 then
    raise exception 'Enter a semester title and valid first and last dates';
  end if;
  if previous.id is not null and (first_day <> previous.starts_on or last_day <> previous.ends_on) and (
    exists(select 1 from public.class_sessions c where c.semester_id = key and c.local_date not between first_day and last_day)
    or exists(select 1 from public.weekly_slots w where w.semester_id = key and w.starts_on not between first_day and last_day)
    or exists(select 1 from public.exam_periods e where e.semester_id = key and (e.starts_on < first_day or e.ends_on > last_day))
  ) then
    raise exception 'Keep linked classes, weekly plans and exams inside the semester dates';
  end if;
  if exists(select 1 from public.semesters s where s.id <> key and daterange(s.starts_on, s.ends_on, '[]') && daterange(first_day, last_day, '[]')) then
    raise exception 'Semester dates overlap another semester';
  end if;
  if previous.id is not null and last_day < previous.ends_on and exists(
    select 1 from public.class_sessions c where c.local_date between first_day and previous.ends_on and c.local_date > last_day
      and (c.state = 'conducted' or exists(select 1 from public.attendance a where a.session_id = c.id))
  ) then
    raise exception 'The last date must include all classes with attendance already recorded';
  end if;
  insert into public.semesters(id, title, starts_on, ends_on, semester_no)
  values(key, trim(data->>'title'), first_day, last_day, sem_no)
  on conflict(id) do update set
    title = excluded.title,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    semester_no = coalesce(excluded.semester_no, public.semesters.semester_no);
  update public.class_sessions set semester_id = key where semester_id is null and local_date between first_day and last_day;
  update public.weekly_slots set semester_id = key where semester_id is null and starts_on between first_day and last_day;
  update public.exam_periods set semester_id = key where semester_id is null and starts_on >= first_day and ends_on <= last_day;
  if data ? 'subjects' then
    delete from public.semester_subjects where semester_id = key;
    insert into public.semester_subjects(semester_id, subject_id) select key, unnest(selected);
  end if;
  for plan in update public.weekly_slots set ends_on = first_day - 1
    where starts_on < first_day and (ends_on is null or ends_on >= first_day) returning id
  loop perform attendx.trim_weekly(plan, first_day - 1); end loop;
  if previous.id is not null and last_day < previous.ends_on then
    for plan in update public.weekly_slots set active = false
      where starts_on > last_day and starts_on <= previous.ends_on and active returning id
    loop perform attendx.trim_weekly(plan, last_day); end loop;
  end if;
  for plan in select id from public.weekly_slots where starts_on between first_day and last_day
  loop perform attendx.trim_weekly(plan, last_day); end loop;
  return key;
end $$;

-- 6. 48-hour Auto-Approve Account Deletion helpers & RPCs.
create function attendx.execute_deletion(request_key uuid, reviewer_key uuid default null, note_text text default null)
returns void language plpgsql security definer set search_path='' as $$
declare
  item public.account_deletion_requests;
  clean_note text := nullif(trim(coalesce(note_text, '')), '');
begin
  select * into item from public.account_deletion_requests
  where id = request_key and status = 'pending' for update;
  if not found then return; end if;

  update public.account_deletion_requests
  set status = 'approved',
      admin_note = coalesce(clean_note, 'Auto-approved after 48-hour grace period'),
      reviewed_by = reviewer_key,
      reviewed_at = now()
  where id = request_key;

  update auth.users
  set banned_until = '2099-01-01 00:00:00+00',
      updated_at = now()
  where id = item.student_id;

  update public.profiles
  set full_name = 'Deleted Student',
      email = 'deleted-' || replace(item.student_id::text, '-', '') || '@deleted.local',
      status = 'rejected',
      maintenance_archived = true,
      updated_at = now()
  where id = item.student_id and role = 'student';

  delete from public.session_roster r
  using public.class_sessions s
  where r.student_id = item.student_id
    and r.session_id = s.id
    and s.state = 'scheduled'
    and s.local_date > attendx.college_day();

  delete from public.push_devices where student_id = item.student_id;
  delete from public.student_sessions where student_id = item.student_id;
  delete from public.student_weekly_slots where student_id = item.student_id;
  delete from public.student_events where student_id = item.student_id;
  delete from public.student_exam_papers where student_id = item.student_id;
  delete from public.student_exam_periods where student_id = item.student_id;
  delete from public.student_subjects where student_id = item.student_id;
  delete from public.student_semesters where student_id = item.student_id;

  update public.student_support_requests
  set status = 'declined', resolved_at = now()
  where student_id = item.student_id and status = 'pending';

  update public.attendance_correction_requests
  set status = 'declined', reviewed_at = now()
  where student_id = item.student_id and status = 'pending';

  insert into public.admin_audit_logs(actor, action, entity, record_key, after_data)
  values(
    reviewer_key,
    'account_deleted',
    'profiles',
    item.student_id::text,
    jsonb_build_object(
      'request_id', item.id,
      'note', coalesce(clean_note, 'Auto-approved after 48-hour grace period'),
      'auto_approved', reviewer_key is null
    )
  );
end $$;

create function public.purge_expired_deletions() returns int
language plpgsql security definer set search_path='' as $$
declare
  req_id uuid;
  processed int := 0;
begin
  perform attendx.schedule_lock();
  for req_id in
    select id from public.account_deletion_requests
    where status = 'pending' and scheduled_delete_at <= clock_timestamp()
    order by scheduled_delete_at
  loop
    perform attendx.execute_deletion(req_id, null, 'Auto-approved after 48-hour grace period');
    processed := processed + 1;
  end loop;
  return processed;
end $$;

create or replace function public.request_account_deletion(reason_text text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  student_row public.profiles;
  clean_reason text := nullif(trim(coalesce(reason_text, '')), '');
  req_id uuid;
  scheduled_at timestamptz;
begin
  if uid is null then
    raise exception 'Sign in first to request account deletion' using errcode = '42501';
  end if;
  perform public.purge_expired_deletions();
  select * into student_row from public.profiles where id = uid;
  if not found then
    raise exception 'Profile not found';
  end if;
  if student_row.role <> 'student' then
    raise exception 'Admin owner accounts cannot be self-deleted';
  end if;
  if student_row.maintenance_archived then
    raise exception 'This account has already been deleted or archived';
  end if;
  if clean_reason is not null and length(clean_reason) > 1000 then
    raise exception 'Reason cannot exceed 1000 characters';
  end if;
  if exists(select 1 from public.account_deletion_requests where student_id = uid and status = 'pending') then
    raise exception 'You already have a pending account deletion request';
  end if;
  perform attendx.check_rate_limit(
    'deletion',
    uid::text,
    interval '24 hours',
    3,
    'Too many account deletion requests. Try again tomorrow.'
  );

  scheduled_at := clock_timestamp() + interval '48 hours';
  insert into public.account_deletion_requests(student_id, reason, scheduled_delete_at)
  values(uid, clean_reason, scheduled_at)
  returning id into req_id;

  insert into public.notifications(student_id, category, title, body)
  select a.id, 'student_support', 'Account deletion requested',
    student_row.full_name || coalesce(' · ' || student_row.enrollment, '') || ' (48h auto-approve)'
  from public.profiles a
  where a.role = 'super_admin' and a.status = 'approved';

  insert into public.notifications(student_id, category, title, body)
  values(
    uid,
    'notice',
    'Account deletion scheduled (48h grace period)',
    'Your account will be permanently deleted in 48 hours unless you cancel the request first.'
  );

  return req_id;
end $$;

create or replace function public.cancel_account_deletion()
returns void language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  item public.account_deletion_requests;
begin
  if uid is null then
    raise exception 'Sign in required' using errcode = '42501';
  end if;
  perform attendx.schedule_lock();
  select * into item
  from public.account_deletion_requests
  where student_id = uid and status = 'pending'
  for update;
  if not found then
    raise exception 'No pending deletion request to withdraw';
  end if;
  if item.scheduled_delete_at <= clock_timestamp() then
    perform attendx.execute_deletion(item.id, null, 'Auto-approved after 48-hour grace period');
    raise exception 'The 48-hour cancellation window has ended and the account was deleted';
  end if;
  update public.account_deletion_requests
  set status = 'cancelled',
      reviewed_at = now()
  where id = item.id;

  insert into public.notifications(student_id, category, title, body)
  values(uid, 'notice', 'Account deletion cancelled', 'Your deletion request was cancelled and your account remains active.');
end $$;

create or replace function public.admin_review_deletion(
  request_key uuid,
  approved_flag boolean,
  note_text text default null
) returns void language plpgsql security definer set search_path='' as $$
declare
  item public.account_deletion_requests;
  clean_note text := nullif(trim(coalesce(note_text, '')), '');
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  perform public.purge_expired_deletions();
  if clean_note is not null and length(clean_note) > 500 then
    raise exception 'Note cannot exceed 500 characters';
  end if;

  select * into item
  from public.account_deletion_requests
  where id = request_key and status = 'pending'
  for update;
  if not found then
    raise exception 'Pending deletion request not found';
  end if;

  if approved_flag then
    perform attendx.execute_deletion(request_key, auth.uid(), clean_note);
  else
    update public.account_deletion_requests
    set status = 'rejected',
        admin_note = clean_note,
        reviewed_by = auth.uid(),
        reviewed_at = now()
    where id = request_key;

    insert into public.notifications(student_id, category, title, body)
    values(
      item.student_id,
      'notice',
      'Account deletion request declined',
      coalesce(clean_note, 'Your Admin reviewed and declined your deletion request.')
    );
  end if;
end $$;

create or replace function public.admin_approval_queue() returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform attendx.require_admin();
  perform public.purge_expired_deletions();
  return jsonb_build_object(
    'pending', (select count(*) from public.registration_requests where status = 'pending'),
    'corrections', (select count(*) from public.attendance_correction_requests where status = 'pending'),
    'support', (select count(*) from public.student_support_requests where status = 'pending'),
    'password', (select count(*) from public.student_support_requests where status = 'pending' and kind = 'password'),
    'placement', (select count(*) from public.student_support_requests where status = 'pending' and kind = 'placement'),
    'deletions', (select count(*) from public.account_deletion_requests where status = 'pending'),
    'recent', coalesce((
      select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
        select p.full_name, p.enrollment, r.created_at, b.name branch, g.name lab_group
        from public.registration_requests r
        join public.profiles p on p.id = r.student_id
        join public.branches b on b.id = p.branch_id
        join public.lab_groups g on g.id = p.lab_group_id
        where r.status = 'pending'
        order by r.created_at desc
        limit 6
      ) q
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.admin_support_dashboard()
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  perform attendx.require_admin();
  perform public.purge_expired_deletions();
  return jsonb_build_object(
    'attendance', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select r.id, r.status, r.created_at, r.reviewed_at, r.reason, r.desired_status, r.recorded_status,
          attendx.projected_status(s.state, roster.exclusion,
            case when not attendx.exam_attendance_paused(s.local_date, s.count_during_exam) then a.status end) current_status,
          attendx.exam_attendance_paused(s.local_date, s.count_during_exam) exam_paused,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          b.name class_branch, g.name class_group, sub.name subject_name, sub.code subject_code,
          s.local_date, s.starts_at, s.ends_at, s.kind, s.location, s.teacher, s.attendance_credit_at,
          component.name component_name, term.title semester_title, term.closed_at semester_closed_at
        from public.attendance_correction_requests r
        join public.session_roster roster on (roster.session_id, roster.student_id) = (r.session_id, r.student_id)
        join public.profiles p on p.id = r.student_id
        join public.class_sessions s on s.id = r.session_id
        join public.subjects sub on sub.id = s.subject_id
        join public.branches b on b.id = roster.branch_id
        join public.lab_groups g on g.id = roster.lab_group_id
        left join public.lab_components component on component.id = s.component_id
        left join public.semesters term on term.id = s.semester_id
        left join public.attendance a on (a.session_id, a.student_id) = (r.session_id, r.student_id)
        order by (r.status = 'pending') desc, r.created_at desc, r.id limit 200
      ) q
    ),
    'support', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select r.id, r.student_id, r.kind, r.status, r.created_at, r.resolved_at,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          b.name current_branch, g.name current_group, rb.name requested_branch, rg.name requested_group
        from public.student_support_requests r
        join public.profiles p on p.id = r.student_id
        left join public.branches b on b.id = p.branch_id
        left join public.lab_groups g on g.id = p.lab_group_id
        left join public.branches rb on rb.id = r.requested_branch
        left join public.lab_groups rg on rg.id = r.requested_group
        order by (r.status = 'pending') desc, r.created_at desc, r.id limit 200
      ) q
    ),
    'deletions', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select d.id, d.student_id, d.reason, d.status, d.admin_note, d.reviewed_at, d.created_at,
          d.scheduled_delete_at,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          p.maintenance_archived, b.name branch_name, g.name group_name
        from public.account_deletion_requests d
        join public.profiles p on p.id = d.student_id
        left join public.branches b on b.id = p.branch_id
        left join public.lab_groups g on g.id = p.lab_group_id
        order by (d.status = 'pending') desc, d.created_at desc, d.id limit 200
      ) q
    )
  );
end $$;

-- 7. Per-student planning helpers & RPCs (Semesters 1..10, Subjects, Timetable, Events, Exams + Admin final override).
create function attendx.student_effective_semester(p_student uuid, p_sem_no int)
returns jsonb language sql stable security definer set search_path='' as $$
  with stu as (
    select * from public.student_semesters where student_id = p_student and semester_no = p_sem_no
  ),
  off as (
    select t.*
    from public.semesters t
    left join stu s on true
    where (s.official_semester_id is not null and t.id = s.official_semester_id)
       or (s.official_semester_id is null and t.semester_no = p_sem_no)
    order by (t.id = s.official_semester_id) desc nulls last, t.starts_on desc
    limit 1
  ),
  eff_start as (
    select coalesce((select starts_on from off), (select starts_on from stu)) as day
  ),
  admin_endsem as (
    select min(coalesce(
      (select min(ep.exam_date) from public.exam_papers ep where ep.period_id = p.id),
      p.starts_on
    )) as first_exam
    from public.exam_periods p
    left join off o on true
    cross join eff_start st
    where p.active and p.exam_kind = 'end_sem'
      and (
        (o.id is not null and (p.semester_id = o.id or p.starts_on between o.starts_on and o.ends_on))
        or (o.id is null and st.day is not null and p.starts_on >= st.day)
      )
  ),
  stu_endsem as (
    select min(coalesce(
      (select min(ep.exam_date) from public.student_exam_papers ep where ep.period_id = p.id),
      p.starts_on
    )) as first_exam
    from public.student_exam_periods p
    where p.student_id = p_student and p.semester_no = p_sem_no and p.active and p.exam_kind = 'end_sem'
  ),
  first_endsem as (
    select coalesce((select first_exam from admin_endsem), (select first_exam from stu_endsem)) as d
  ),
  base_end as (
    select coalesce((select ends_on from off), (select ends_on from stu)) as d
  ),
  computed_end as (
    select case
      when fe.d is not null and be.d is not null then greatest(st.day, least(be.d, (fe.d - 1)::date))
      when fe.d is not null then greatest(st.day, (fe.d - 1)::date)
      else be.d
    end as d
    from first_endsem fe cross join base_end be cross join eff_start st
  )
  select jsonb_build_object(
    'semester_no', p_sem_no,
    'title', coalesce((select title from off), (select title from stu), 'Semester ' || p_sem_no::text),
    'starts_on', (select day from eff_start),
    'ends_on', (select d from base_end),
    'effective_end_on', (select d from computed_end),
    'end_sem_first_exam', (select d from first_endsem),
    'official_semester_id', (select id from off),
    'locked', exists(select 1 from off),
    'configured', exists(select 1 from off) or exists(select 1 from stu)
  )
$$;

create function attendx.student_date_blocked(p_student uuid, p_sem_no int, p_day date)
returns text language sql stable security definer set search_path='' as $$
  with prof as (
    select branch_id, lab_group_id from public.profiles where id = p_student
  ),
  sem as (
    select (attendx.student_effective_semester(p_student, p_sem_no)->>'effective_end_on')::date as end_day,
           (attendx.student_effective_semester(p_student, p_sem_no)->>'starts_on')::date as start_day
  )
  select case
    when p_day is null then 'invalid'
    when (select start_day from sem) is not null and p_day < (select start_day from sem) then 'outside_semester'
    when (select end_day from sem) is not null and p_day > (select end_day from sem) then 'after_semester_end'
    when extract(isodow from p_day) = 7 then 'sunday'
    when exists(select 1 from public.official_holidays h where h.holiday_date = p_day and h.active) then 'festival'
    when exists(
      select 1 from public.college_events e, prof p
      where e.event_date = p_day and attendx.event_matches(e.id, p.branch_id, p.lab_group_id)
    ) then 'holiday'
    when exists(
      select 1 from public.student_events se
      where se.student_id = p_student and se.event_date = p_day and se.active
    ) then 'event'
    when exists(
      select 1 from public.exam_periods ep where ep.active and p_day between ep.starts_on and ep.ends_on
    ) or exists(
      select 1 from public.student_exam_periods sep
      where sep.student_id = p_student and sep.semester_no = p_sem_no and sep.active and p_day between sep.starts_on and sep.ends_on
    ) then 'exam'
    else null
  end
$$;

create function public.student_set_semester(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  title_txt text := trim(coalesce(data->>'title', ''));
  start_day date := nullif(data->>'starts_on', '')::date;
  end_day date := nullif(data->>'ends_on', '')::date;
  row_id uuid;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 10 then
    raise exception 'Choose a semester between 1 and 10';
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
  return row_id;
end $$;

create function public.student_save_subject(data jsonb) returns uuid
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
  if sem_no is null or sem_no not between 1 and 10 or length(sub_name) not between 1 and 120 or length(sub_code) not between 1 and 30 then
    raise exception 'Enter valid semester, subject name and code';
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

create function public.student_remove_subject(subject_key uuid) returns text
language plpgsql security definer set search_path='' as $$
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if exists(select 1 from public.student_sessions where student_id = auth.uid() and student_subject_id = subject_key and attendance_status is not null) then
    update public.student_subjects set active = false where id = subject_key and student_id = auth.uid();
    return 'archived';
  end if;
  delete from public.student_subjects where id = subject_key and student_id = auth.uid();
  if not found then raise exception 'Subject not found'; end if;
  return 'deleted';
end $$;

create function attendx.fill_student_slot(slot_key uuid) returns int
language plpgsql security definer set search_path='' as $$
declare
  sl public.student_weekly_slots;
  sem jsonb;
  sem_start date;
  sem_end date;
  today date := attendx.college_day();
  scan_from date;
  scan_to date;
  d date;
  added int := 0;
begin
  select * into sl from public.student_weekly_slots where id = slot_key and active;
  if not found then return 0; end if;
  sem := attendx.student_effective_semester(sl.student_id, sl.semester_no);
  sem_start := (sem->>'starts_on')::date;
  sem_end := (sem->>'effective_end_on')::date;
  scan_from := greatest(sl.starts_on, coalesce(sem_start, today - 60), today - 60);
  scan_to := least(coalesce(sl.ends_on, today + 30), coalesce(sem_end, today + 30), today + 30);
  if scan_to < scan_from then return 0; end if;

  for d in
    select dt::date
    from generate_series(scan_from, scan_to, '1 day') dt
    where extract(isodow from dt) = sl.weekday
  loop
    if attendx.student_date_blocked(sl.student_id, sl.semester_no, d) is not null then
      continue;
    end if;
    insert into public.student_sessions(
      student_id, semester_no, student_subject_id, weekly_slot_id, kind,
      local_date, start_time, end_time, location, teacher
    )
    values(
      sl.student_id, sl.semester_no, sl.student_subject_id, sl.id, sl.kind,
      d, sl.start_time, sl.end_time, sl.location, sl.teacher
    )
    on conflict(student_id, weekly_slot_id, local_date) where weekly_slot_id is not null do nothing;
    if found then added := added + 1; end if;
  end loop;
  return added;
end $$;

create function public.student_save_weekly_slot(data jsonb) returns uuid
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
  if sem_no is null or sem_no not between 1 and 10 or wd is null or wd not between 1 and 6 then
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

create function public.student_delete_weekly_slot(slot_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  update public.student_weekly_slots set active = false, updated_at = now()
  where id = slot_key and student_id = auth.uid();
  if not found then raise exception 'Weekly slot not found'; end if;
  delete from public.student_sessions
  where weekly_slot_id = slot_key and student_id = auth.uid() and attendance_status is null and local_date > attendx.college_day();
end $$;

create function public.student_save_session(data jsonb) returns uuid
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
  if sem_no is null or sem_no not between 1 and 10 or day is null or st is null or et is null or et <= st then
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

create function public.student_cancel_session(session_key uuid, cancel_flag boolean, reason_text text default null)
returns void language plpgsql security definer set search_path='' as $$
declare uid uuid := auth.uid();
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if exists(select 1 from public.session_roster where session_id = session_key and student_id = uid) then
    raise exception 'Official Admin sessions cannot be modified or uncancelled';
  end if;
  update public.student_sessions
  set state = case when cancel_flag then 'cancelled'::public.session_state else 'scheduled'::public.session_state end,
      cancellation_reason = case when cancel_flag then nullif(trim(coalesce(reason_text, '')), '') else null end
  where id = session_key and student_id = uid;
  if not found then raise exception 'Class not found'; end if;
end $$;

create function public.student_mark_personal_attendance(session_key uuid, new_status public.attendance_state)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  item public.student_sessions;
  block_reason text;
  stamp timestamptz := now();
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if new_status is null or new_status not in ('present', 'absent') then
    raise exception 'Choose Present or Absent';
  end if;
  select * into item from public.student_sessions where id = session_key and student_id = uid for update;
  if not found or item.state = 'cancelled' then
    raise exception 'Scheduled class not found';
  end if;
  if item.local_date > attendx.college_day() then
    raise exception 'Future classes cannot be marked yet';
  end if;
  block_reason := attendx.student_date_blocked(uid, item.semester_no, item.local_date);
  if block_reason is not null then
    raise exception 'Attendance does not count on Sundays, holidays, events, exams, or outside semester dates';
  end if;
  update public.student_sessions
  set attendance_status = new_status, recorded_at = stamp
  where id = session_key;
  return stamp;
end $$;

create function public.student_save_event(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  ev_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  title_txt text := trim(coalesce(data->>'title', ''));
  ev_day date := nullif(data->>'event_date', '')::date;
  ev_kind text := coalesce(nullif(trim(data->>'kind'), ''), 'holiday');
  ev_desc text := coalesce(trim(data->>'description'), '');
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 10 or ev_day is null or length(title_txt) not between 2 and 120 or ev_kind not in ('holiday', 'event') then
    raise exception 'Enter a valid event date, category and title';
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

create function public.student_remove_event(event_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  delete from public.student_events where id = event_key and student_id = auth.uid();
  if not found then raise exception 'Event not found or managed by Admin'; end if;
end $$;

create function public.student_save_exam_period(data jsonb) returns uuid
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
  if sem_no is null or sem_no not between 1 and 10 or length(title_txt) not between 2 and 120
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

create function public.student_delete_exam_period(period_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  delete from public.student_exam_periods where id = period_key and student_id = auth.uid();
  if not found then raise exception 'Exam period not found or managed by Admin'; end if;
end $$;

create function public.student_save_exam_paper(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  paper_id uuid := coalesce(nullif(data->>'id', '')::uuid, gen_random_uuid());
  per public.student_exam_periods;
  sub_name text := trim(coalesce(data->>'subject_name', ''));
  sub_code text := upper(trim(coalesce(data->>'subject_code', '')));
  ex_day date := nullif(data->>'exam_date', '')::date;
  st time := nullif(data->>'starts_at', '')::time;
  et time := nullif(data->>'ends_at', '')::time;
  loc text := coalesce(trim(data->>'location'), '');
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  select * into per from public.student_exam_periods where id = (data->>'period_id')::uuid and student_id = uid and active;
  if not found or ex_day is null or ex_day not between per.starts_on and per.ends_on or length(sub_name) not between 1 and 120 then
    raise exception 'Choose a valid subject and date inside the exam period';
  end if;
  if st is not null and et is not null and et <= st then
    raise exception 'Exam end time must be after start time';
  end if;
  insert into public.student_exam_papers(id, student_id, period_id, subject_code, subject_name, exam_date, starts_at, ends_at, location)
  values(paper_id, uid, per.id, sub_code, sub_name, ex_day, st, et, loc)
  on conflict(id) do update set
    subject_code = excluded.subject_code,
    subject_name = excluded.subject_name,
    exam_date = excluded.exam_date,
    starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    location = excluded.location
  where public.student_exam_papers.student_id = uid;
  return paper_id;
end $$;

create function public.student_delete_exam_paper(paper_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  delete from public.student_exam_papers where id = paper_key and student_id = auth.uid();
  if not found then raise exception 'Exam paper not found or managed by Admin'; end if;
end $$;

-- 8. Unified per-semester Student Workspace Snapshot (Strict semester isolation, total-classes %, Admin finality).
create function public.student_workspace_overview(p_semester_no int default 1, p_today date default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  cfg public.app_settings;
  prof public.profiles;
  today_d date := coalesce(p_today, attendx.college_day());
  sem_no int := coalesce(p_semester_no, 1);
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
  if sem_no not between 1 and 10 then
    raise exception 'Choose a semester between 1 and 10';
  end if;
  select * into cfg from public.app_settings;
  select * into prof from public.profiles where id = uid;

  -- Keep active personal weekly slots materialized when viewing the semester.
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
          or (sem_start is null and h.semester_id is null and p_semester_no = 1)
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
      select s.id, s.name, s.code, s.teaching_kind::text as teaching_kind, 'admin'::text as source, true as locked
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
      select a.id, a.name, a.code, a.teaching_kind, a.source, a.locked,
        coalesce(st.total, 0) as total, coalesce(st.attended, 0) as attended, coalesce(st.missed, 0) as missed
      from admin_subject_catalog a
      left join subject_totals st on st.subject_code = upper(trim(a.code))
      union all
      select ss.id, ss.name, ss.code, ss.teaching_kind::text as teaching_kind, 'student'::text as source, false as locked,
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
        from generate_series(1, 10) n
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
        where cs.local_date between today_d - 45 and today_d + 45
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
        where oh.active and oh.holiday_date >= today_d - 45
      ), '[]'::jsonb),
      'college_events', coalesce((
        select jsonb_agg(to_jsonb(e) || jsonb_build_object('locked', true, 'source', 'admin') order by e.event_date)
        from public.college_events e
        where e.event_date >= today_d - 45 and attendx.has_event(e.id)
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

-- 9. Grants & cron schedule for 48h auto-deletion purge.
revoke all on function attendx.execute_deletion(uuid, uuid, text),
  attendx.student_effective_semester(uuid, int),
  attendx.student_date_blocked(uuid, int, date),
  attendx.admin_semester_cutoff(uuid),
  attendx.fill_student_slot(uuid)
  from public, anon, authenticated;

revoke all on function public.purge_expired_deletions(),
  public.admin_official_holiday(jsonb),
  public.student_set_semester(jsonb),
  public.student_save_subject(jsonb),
  public.student_remove_subject(uuid),
  public.student_save_weekly_slot(jsonb),
  public.student_delete_weekly_slot(uuid),
  public.student_save_session(jsonb),
  public.student_cancel_session(uuid, boolean, text),
  public.student_mark_personal_attendance(uuid, public.attendance_state),
  public.student_save_event(jsonb),
  public.student_remove_event(uuid),
  public.student_save_exam_period(jsonb),
  public.student_delete_exam_period(uuid),
  public.student_save_exam_paper(jsonb),
  public.student_delete_exam_paper(uuid),
  public.student_workspace_overview(int, date)
  from public, anon, authenticated;

grant execute on function public.purge_expired_deletions(),
  public.admin_official_holiday(jsonb),
  public.student_set_semester(jsonb),
  public.student_save_subject(jsonb),
  public.student_remove_subject(uuid),
  public.student_save_weekly_slot(jsonb),
  public.student_delete_weekly_slot(uuid),
  public.student_save_session(jsonb),
  public.student_cancel_session(uuid, boolean, text),
  public.student_mark_personal_attendance(uuid, public.attendance_state),
  public.student_save_event(jsonb),
  public.student_remove_event(uuid),
  public.student_save_exam_period(jsonb),
  public.student_delete_exam_period(uuid),
  public.student_save_exam_paper(jsonb),
  public.student_delete_exam_paper(uuid),
  public.student_workspace_overview(int, date)
  to authenticated;

grant execute on function public.purge_expired_deletions() to service_role;

do $$
begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule(
      'attendx-deletion-purge',
      '*/5 * * * *',
      'select public.purge_expired_deletions()'
    );
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

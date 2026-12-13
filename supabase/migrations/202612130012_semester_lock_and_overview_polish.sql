begin;

-- 1. Enforce one-time self-service semester change per student; further changes require Admin review.
alter table public.profiles
  add column if not exists semester_locked boolean not null default false;

create or replace function public.student_set_semester(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sem_no int := (data->>'semester_no')::int;
  title_txt text := trim(coalesce(data->>'title', ''));
  start_day date := coalesce(nullif(data->>'starts_on', '')::date, attendx.college_day());
  end_day date := nullif(data->>'ends_on', '')::date;
  prof public.profiles;
  row_id uuid;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no is null or sem_no not between 1 and 8 then
    raise exception 'Choose a semester between 1 and 8';
  end if;
  select * into prof from public.profiles where id = uid for update;
  if prof.semester_no is distinct from sem_no then
    if prof.semester_locked then
      raise exception 'Semester can only be changed once. Send a request to Admin for another change.';
    end if;
    update public.profiles
    set semester_no = sem_no, semester_locked = true, updated_at = now()
    where id = uid;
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

-- 2. Extend student_support_requests to support semester change requests.
do $$
declare cname text;
begin
  for cname in
    select c.conname
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where n.nspname = 'public'
      and t.relname = 'student_support_requests'
      and c.contype = 'c'
      and (
        pg_get_constraintdef(c.oid) ilike '%kind%'
        or pg_get_constraintdef(c.oid) ilike '%requested_branch%'
      )
  loop
    execute format('alter table public.student_support_requests drop constraint %I', cname);
  end loop;
end $$;

alter table public.student_support_requests
  add column if not exists requested_semester int check(requested_semester is null or requested_semester between 1 and 8);

alter table public.student_support_requests
  add constraint student_support_requests_kind_check
    check(kind in ('password', 'placement', 'semester')),
  add constraint student_support_requests_placement_check
    check((kind = 'placement') = (requested_branch is not null and requested_group is not null)),
  add constraint student_support_requests_semester_check
    check((kind = 'semester') = (requested_semester is not null));

create or replace function public.student_request_semester(semester_key int) returns void
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  prof public.profiles;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if semester_key is null or semester_key not between 1 and 8 then
    raise exception 'Choose a semester between 1 and 8';
  end if;
  select * into prof from public.profiles where id = uid;
  if prof.semester_no = semester_key then
    raise exception 'Your profile is already on this semester';
  end if;
  insert into public.student_support_requests(student_id, kind, requested_semester)
  values(uid, 'semester', semester_key)
  on conflict(student_id, kind) where status = 'pending' do update
  set requested_semester = excluded.requested_semester
  where public.student_support_requests.requested_semester is distinct from excluded.requested_semester;
  if found then
    perform attendx.notify_support(uid, 'Semester change requested');
  end if;
end $$;

create or replace function public.admin_review_support(request_key uuid, accepted boolean) returns void
language plpgsql security definer set search_path='' as $$
declare item public.student_support_requests;
begin
  perform attendx.require_admin();
  perform attendx.schedule_lock();
  select * into item from public.student_support_requests r where r.id = request_key and r.status = 'pending' for update;
  if not found then raise exception 'This request has already been reviewed'; end if;
  if accepted is null or (accepted and item.kind = 'password') then
    raise exception 'Use the temporary password action';
  end if;
  if accepted then
    if item.kind = 'placement' then
      perform public.admin_assign_student(item.student_id, item.requested_branch, item.requested_group);
    elsif item.kind = 'semester' then
      update public.profiles
      set semester_no = item.requested_semester, semester_locked = true, updated_at = now()
      where id = item.student_id;
      insert into public.notifications(student_id, category, title, body)
      values(
        item.student_id,
        'registration',
        'Semester updated',
        'Your semester has been updated to Semester ' || item.requested_semester::text || '.'
      );
    end if;
  elsif item.kind = 'semester' then
    insert into public.notifications(student_id, category, title, body)
    values(
      item.student_id,
      'registration',
      'Semester request declined',
      'Your request to move to Semester ' || item.requested_semester::text || ' was declined.'
    );
  end if;
  update public.student_support_requests
  set status = case when accepted then 'resolved' else 'declined' end,
      resolved_at = now()
  where id = request_key;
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
          p.semester_no current_semester, r.requested_semester,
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

revoke all on function public.student_request_semester(int) from public, anon, authenticated;
grant execute on function public.student_request_semester(int) to authenticated;

notify pgrst, 'reload schema';
commit;

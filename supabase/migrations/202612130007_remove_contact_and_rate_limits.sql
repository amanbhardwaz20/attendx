begin;

-- Remove Contact Admin feature to prevent peer abuse/spam.
drop trigger if exists signal_contact on public.contact_messages;
drop function if exists public.submit_contact_message(text, text, text, text);
drop function if exists public.admin_reply_contact_message(uuid, text, boolean);
drop table if exists public.contact_messages;

-- Shared database rate limiter backed by attendx.auth_attempts.
create or replace function attendx.check_rate_limit(
  action_name text,
  bucket_raw text,
  window_interval interval,
  max_hits int,
  limit_message text
) returns void
language plpgsql security definer set search_path='' as $$
declare
  bucket_digest text := encode(sha256(convert_to(coalesce(bucket_raw, ''), 'UTF8')), 'hex');
  period_start timestamptz := date_bin(window_interval, clock_timestamp(), '2026-01-01 00:00:00+00');
  hits int;
begin
  insert into attendx.auth_attempts(action, bucket_key, bucket)
  values(action_name, bucket_digest, period_start)
  on conflict(action, bucket_key, bucket) do update
    set attempts = least(attendx.auth_attempts.attempts + 1, 1000)
  returning attempts into hits;

  if hits = 1 and random() < 0.02 then
    delete from attendx.auth_attempts where bucket < clock_timestamp() - interval '2 days';
  end if;

  if hits > max_hits then
    raise exception '%', limit_message;
  end if;
end $$;
revoke all on function attendx.check_rate_limit(text, text, interval, int, text) from public, anon, authenticated;

-- Rate-limit student attendance toggles (max 40 per 15 mins per student).
create or replace function public.student_set_attendance(session_key uuid, new_status public.attendance_state)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare student_key uuid := auth.uid(); item public.class_sessions; stamp timestamptz;
begin
  perform pg_advisory_xact_lock_shared(874623, 1);
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  perform attendx.check_rate_limit(
    'mark',
    student_key::text,
    interval '15 minutes',
    40,
    'Too many attendance updates in a short time. Wait a few minutes.'
  );
  if new_status is null or new_status not in ('present', 'absent') then
    raise exception 'Choose Present or Absent';
  end if;
  select * into item from public.class_sessions where id = session_key for share;
  if not found or item.state = 'cancelled' or not exists(
    select 1 from public.session_roster where session_id = session_key and student_id = student_key and exclusion is null
  ) then
    raise exception 'You are not eligible for this session' using errcode = '42501';
  end if;
  if item.attendance_credit_at is not null then
    raise exception 'Attendance was already credited by the college';
  end if;
  if attendx.exam_attendance_paused(item.local_date, item.count_during_exam) then
    raise exception 'Attendance is paused for this class during exams';
  end if;
  if item.local_date <> (clock_timestamp() at time zone (select timezone from public.app_settings))::date then
    raise exception 'You can change attendance on the class date. Request a correction for a past date.';
  end if;
  if exists(select 1 from public.attendance a where a.session_id = session_key and a.student_id = student_key and a.correction_reason is not null) then
    raise exception 'This mark was corrected by the college. Contact student support.';
  end if;
  insert into public.attendance(session_id, student_id, status, recorded_by)
  values(session_key, student_key, new_status, student_key)
  on conflict(session_id, student_id) do update
    set status = excluded.status,
        recorded_by = excluded.recorded_by,
        correction_reason = null,
        updated_at = now()
  where public.attendance.correction_reason is null
    and public.attendance.status is distinct from excluded.status
  returning recorded_at into stamp;
  if stamp is null then
    if exists(select 1 from public.attendance a where a.session_id = session_key and a.student_id = student_key and a.correction_reason is not null) then
      raise exception 'Your administrator changed this mark. Refresh the timetable.';
    end if;
    select a.recorded_at into stamp from public.attendance a where a.session_id = session_key and a.student_id = student_key;
  end if;
  return stamp;
end $$;

-- Rate-limit past-date correction requests (max 10 per 15 mins per student).
create or replace function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
declare recorded public.attendance_state;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  perform attendx.check_rate_limit(
    'correction',
    auth.uid()::text,
    interval '15 minutes',
    10,
    'Too many correction requests recently. Wait a few minutes.'
  );
  if new_status is null or new_status not in ('present', 'absent') or coalesce(length(trim(explanation)), 0) not between 3 and 500 then
    raise exception 'Choose an attendance status and enter a reason of 3 to 500 characters';
  end if;
  perform pg_advisory_xact_lock_shared(874623, 1);
  if exists(
    select 1 from public.class_sessions c join public.semesters t
    on c.local_date between t.starts_on and t.ends_on
    where c.id = session_key and t.closed_at is not null
  ) then
    raise exception 'This semester is finalized and its attendance is locked';
  end if;
  select coalesce(a.status, 'pending'::public.attendance_state) into recorded
  from public.session_roster r
  join public.class_sessions s on s.id = r.session_id
  left join public.attendance a on a.session_id = r.session_id and a.student_id = r.student_id
  where r.session_id = session_key
    and r.student_id = auth.uid()
    and r.exclusion is null
    and s.removed_at is null
    and s.attendance_credit_at is null
    and s.state <> 'cancelled'
    and s.local_date < attendx.college_day()
    and not attendx.exam_attendance_paused(s.local_date, s.count_during_exam);
  if not found then
    raise exception 'Corrections can be requested for eligible past sessions only';
  end if;
  if recorded = new_status then
    raise exception 'Attendance is already marked %. Refresh the timetable.', recorded;
  end if;
  insert into public.attendance_correction_requests(session_id, student_id, desired_status, reason, recorded_status)
  values(session_key, auth.uid(), new_status, trim(explanation), recorded)
  on conflict(session_id, student_id) where status = 'pending' do update
    set desired_status = excluded.desired_status,
        reason = excluded.reason,
        recorded_status = excluded.recorded_status,
        created_at = now();
end $$;

-- Rate-limit password reset requests (max 3 per 15 mins per college ID).
create or replace function public.request_student_password_reset(college_id text) returns void
language plpgsql security definer set search_path='' as $$
declare student_key uuid; clean_id text := upper(trim(coalesce(college_id, '')));
begin
  perform attendx.check_rate_limit(
    'pwd_reset',
    clean_id,
    interval '15 minutes',
    3,
    'Too many reset requests for this ID. Wait a few minutes.'
  );
  select id into student_key from public.profiles where enrollment = clean_id and role = 'student' and status = 'approved';
  if not found then return; end if;
  insert into public.student_support_requests(student_id, kind) values(student_key, 'password') on conflict do nothing;
  if found then perform attendx.notify_support(student_key, 'Student password reset requested'); end if;
end $$;

-- Rate-limit account deletion requests & withdrawals (max 3 submissions / 5 withdrawals per 24h).
create or replace function public.request_account_deletion(reason_text text default null)
returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  student_row public.profiles;
  clean_reason text := nullif(trim(coalesce(reason_text, '')), '');
  req_id uuid;
begin
  if uid is null then
    raise exception 'Sign in first to request account deletion' using errcode = '42501';
  end if;
  select * into student_row from public.profiles where id = uid;
  if not found then
    raise exception 'Profile not found';
  end if;
  if student_row.role <> 'student' then
    raise exception 'Super admin owner accounts cannot be self-deleted';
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

  insert into public.account_deletion_requests(student_id, reason)
  values(uid, clean_reason)
  returning id into req_id;

  insert into public.notifications(student_id, category, title, body)
  select a.id, 'student_support', 'Account deletion requested',
    student_row.full_name || coalesce(' · ' || student_row.enrollment, '')
  from public.profiles a
  where a.role = 'super_admin' and a.status = 'approved';

  return req_id;
end $$;

create or replace function public.cancel_account_deletion()
returns void
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'Sign in required' using errcode = '42501';
  end if;
  perform attendx.check_rate_limit(
    'cancel_deletion',
    uid::text,
    interval '24 hours',
    5,
    'Too many withdrawal attempts. Try again tomorrow.'
  );
  update public.account_deletion_requests
  set status = 'cancelled',
      reviewed_at = now()
  where student_id = uid and status = 'pending';
  if not found then
    raise exception 'No pending deletion request to withdraw';
  end if;
end $$;

-- Update queue & dashboard without contact messages.
create or replace function public.admin_approval_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform attendx.require_admin();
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
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform attendx.require_admin();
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

revoke all on function public.admin_approval_queue() from public, anon, authenticated;
grant execute on function public.admin_approval_queue() to authenticated;

revoke all on function public.admin_support_dashboard() from public, anon, authenticated;
grant execute on function public.admin_support_dashboard() to authenticated;

notify pgrst, 'reload schema';
commit;

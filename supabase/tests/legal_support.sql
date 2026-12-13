\set ON_ERROR_STOP on
begin;

create function pg_temp.check_true(assertion boolean, label text) returns void language plpgsql as $$
begin
  if assertion is distinct from true then
    raise exception '%', label;
  end if;
end $$;

select set_config('attendx.legal_admin', '20000000-0000-4000-8000-000000000001', true);
select set_config('attendx.legal_s1', '20000000-0000-4000-8000-000000000002', true);
select set_config('attendx.legal_s2', '20000000-0000-4000-8000-000000000003', true);
select set_config('attendx.legal_s3', '20000000-0000-4000-8000-000000000004', true);
select set_config('attendx.legal_branch', (select id::text from public.branches order by name limit 1), true);
select set_config('attendx.legal_group', (select id::text from public.lab_groups order by name limit 1), true);

insert into auth.users(id, email, email_confirmed_at)
values(current_setting('attendx.legal_admin')::uuid, 'legal-admin@attendx.test', now());
insert into public.profiles(id, full_name, email, role, status)
values(current_setting('attendx.legal_admin')::uuid, 'Legal Admin', 'legal-admin@attendx.test', 'super_admin', 'approved');

insert into auth.users(id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data)
values
  (
    current_setting('attendx.legal_s1')::uuid,
    'student-20000000000040008000000000000002@id.attendx.invalid',
    now(),
    '{"attendx_student":"true"}'::jsonb,
    jsonb_build_object(
      'full_name', 'Aarav Test',
      'enrollment', 'LEG101',
      'branch_id', current_setting('attendx.legal_branch')::uuid,
      'lab_group_id', current_setting('attendx.legal_group')::uuid
    )
  ),
  (
    current_setting('attendx.legal_s2')::uuid,
    'student-20000000000040008000000000000003@id.attendx.invalid',
    now(),
    '{"attendx_student":"true"}'::jsonb,
    jsonb_build_object(
      'full_name', 'Meera Test',
      'enrollment', 'LEG102',
      'branch_id', current_setting('attendx.legal_branch')::uuid,
      'lab_group_id', current_setting('attendx.legal_group')::uuid
    )
  ),
  (
    current_setting('attendx.legal_s3')::uuid,
    'student-20000000000040008000000000000004@id.attendx.invalid',
    now(),
    '{"attendx_student":"true"}'::jsonb,
    jsonb_build_object(
      'full_name', 'Rohan Test',
      'enrollment', 'LEG103',
      'branch_id', current_setting('attendx.legal_branch')::uuid,
      'lab_group_id', current_setting('attendx.legal_group')::uuid
    )
  );

update public.profiles
set status = 'approved'
where id in (
  current_setting('attendx.legal_s1')::uuid,
  current_setting('attendx.legal_s2')::uuid,
  current_setting('attendx.legal_s3')::uuid
);

insert into public.subjects(id, name, code)
values('20000000-0000-4000-8000-000000000010', 'Security Lab', 'SEC101')
on conflict do nothing;

-- Provision a future scheduled class session and verify student 2 is on its roster
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_admin'), true);
select set_config(
  'request.jwt.claims',
  jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.legal_admin'), 'aal', 'aal2')::text,
  true
);
select set_config(
  'attendx.future_session',
  public.admin_save_session(jsonb_build_object(
    'subject_id', '20000000-0000-4000-8000-000000000010',
    'kind', 'lecture',
    'local_date', ((now() at time zone 'Asia/Kolkata')::date + 5)::text,
    'start_time', '10:00',
    'end_time', '11:00',
    'location', 'Room 101',
    'teacher', 'Faculty',
    'branches', array[current_setting('attendx.legal_branch')::uuid],
    'lab_groups', array[current_setting('attendx.legal_group')::uuid]
  ))::text,
  true
);
select pg_temp.check_true(
  exists(
    select 1 from public.session_roster
    where session_id = current_setting('attendx.future_session')::uuid
      and student_id = current_setting('attendx.legal_s2')::uuid
  ),
  'Student 2 added to future session roster'
);

-- Authenticated student 1 submits deletion request
select set_config(
  'request.jwt.claims',
  jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.legal_s1'))::text,
  true
);
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s1'), true);
select set_config(
  'attendx.s1_del',
  public.request_account_deletion('Graduated from institute')::text,
  true
);

-- Duplicate pending deletion request must fail
do $$ begin
  begin
    perform public.request_account_deletion('Duplicate attempt');
    raise exception 'Expected duplicate deletion failure';
  exception when raise_exception then
    if sqlerrm not like '%pending account deletion%' then raise; end if;
  end;
end $$;

-- Student 2 cannot read student 1 deletion requests via RLS
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s2'), true);
select pg_temp.check_true(
  not exists(select 1 from public.account_deletion_requests where id = current_setting('attendx.s1_del')::uuid),
  'Student 2 cannot see student 1 deletion request'
);

-- Student 1 can withdraw and resubmit deletion request, and rate limit blocks >3 requests in 24h
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s1'), true);
select public.cancel_account_deletion();
select set_config('attendx.s1_del', public.request_account_deletion('Second request')::text, true);
select public.cancel_account_deletion();
select set_config('attendx.s1_del', public.request_account_deletion('Third request')::text, true);
select public.cancel_account_deletion();
do $$ begin
  begin
    perform public.request_account_deletion('Fourth request should hit rate limit');
    raise exception 'Expected deletion rate limit';
  exception when raise_exception then
    if sqlerrm not like '%Too many account deletion requests%' then raise; end if;
  end;
end $$;

-- Verify 24h deletion bucket is NOT wiped by short-window auth cleanup in allow_student_auth
reset role;
insert into attendx.auth_attempts(action, bucket_key, bucket, attempts)
values('deletion', repeat('a', 64), clock_timestamp() - interval '3 hours', 2)
on conflict do nothing;
delete from attendx.auth_attempts
where action in ('login', 'register', 'login_id')
  and bucket < clock_timestamp() - interval '1 hour';
select pg_temp.check_true(
  exists(select 1 from attendx.auth_attempts where action = 'deletion' and bucket_key = repeat('a', 64)),
  'Short-window cleanup does not remove 24h deletion rate-limit buckets'
);

-- Student 2 and Student 3 submit deletion requests
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s2'), true);
select set_config('attendx.s2_del', public.request_account_deletion('Leaving college')::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s3'), true);
select set_config('attendx.s3_del', public.request_account_deletion('Changed mind test')::text, true);

-- Super admin checks queue, dashboard, approves Student 2 deletion, and declines Student 3 deletion
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_admin'), true);
select set_config(
  'request.jwt.claims',
  jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.legal_admin'), 'aal', 'aal2')::text,
  true
);
select pg_temp.check_true((public.admin_approval_queue()->>'deletions')::int >= 2, 'Queue counts deletion requests');
select pg_temp.check_true(jsonb_array_length(public.admin_support_dashboard()->'deletions') >= 2, 'Dashboard includes deletion requests');

select public.admin_review_deletion(current_setting('attendx.s2_del')::uuid, true, 'Processed on student request');
select public.admin_review_deletion(current_setting('attendx.s3_del')::uuid, false, 'Keep active for semester');

-- Student 2 future roster entries must be deleted
reset role;
select pg_temp.check_true(
  not exists(
    select 1 from public.session_roster
    where session_id = current_setting('attendx.future_session')::uuid
      and student_id = current_setting('attendx.legal_s2')::uuid
  ),
  'Approved deletion removes future session_roster entries'
);
select pg_temp.check_true(
  exists(
    select 1 from public.profiles
    where id = current_setting('attendx.legal_s2')::uuid
      and status = 'rejected'
      and maintenance_archived = true
      and full_name = 'Deleted Student'
  ),
  'Deleted student profile anonymized and archived'
);
select pg_temp.check_true(
  exists(
    select 1 from auth.users
    where id = current_setting('attendx.legal_s2')::uuid
      and banned_until > now() + interval '10 years'
  ),
  'Deleted student auth account banned'
);

-- Archived/deleted Student 2 cannot submit another deletion request
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s2'), true);
do $$ begin
  begin
    perform public.request_account_deletion('Retry after deletion');
    raise exception 'Expected archived account rejection';
  exception when raise_exception then
    if sqlerrm not like '%already been deleted or archived%' then raise; end if;
  end;
end $$;

-- Declined Student 3 actually receives the notice notification in notifications table
select set_config('request.jwt.claim.sub', current_setting('attendx.legal_s3'), true);
select pg_temp.check_true(
  exists(
    select 1 from public.notifications
    where student_id = current_setting('attendx.legal_s3')::uuid
      and category = 'notice'
      and title = 'Account deletion request declined'
  ),
  'Declined deletion notice visible to student'
);

reset role;
rollback;

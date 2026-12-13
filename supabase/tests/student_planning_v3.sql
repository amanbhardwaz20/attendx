\set ON_ERROR_STOP on
begin;

create function pg_temp.check_true(assertion boolean, label text) returns void language plpgsql as $$
begin
  if assertion is distinct from true then
    raise exception '%', label;
  end if;
end $$;

-- 1. Verify official 2026 Gujarat GAD + Central DoPT holiday seeds and Sunday rule
select pg_temp.check_true(
  (select count(*) = 25 from public.official_holidays where active),
  '25 approved 2026 Gujarat and Central holidays are seeded'
);
select pg_temp.check_true(
  attendx.holiday('2026-12-20'::date, null, null),
  'Sunday is automatically treated as a holiday'
);
select pg_temp.check_true(
  attendx.holiday('2026-12-25'::date, null, null),
  'Christmas festival is treated as a holiday'
);
select pg_temp.check_true(
  attendx.holiday('2026-01-14'::date, null, null),
  'Makar Sankranti (Gujarat GAD) is treated as a holiday'
);

select set_config('attendx.v3_admin', '30000000-0000-4000-8000-000000000001', true);
select set_config('attendx.v3_s1', '30000000-0000-4000-8000-000000000002', true);
select set_config('attendx.v3_s2', '30000000-0000-4000-8000-000000000003', true);
select set_config('attendx.v3_branch', (select id::text from public.branches where name = 'CSE 1'), true);
select set_config('attendx.v3_group', (select id::text from public.lab_groups where name = 'LG1'), true);
select set_config(
  'attendx.v3_workday',
  (
    select max(d)::text
    from generate_series(public.attendx_today() - 10, public.attendx_today(), interval '1 day') g(d)
    where extract(isodow from d) <> 7
      and not exists(select 1 from public.official_holidays h where h.holiday_date = d::date and h.active)
  ),
  true
);

insert into auth.users(id, email, email_confirmed_at)
values(current_setting('attendx.v3_admin')::uuid, 'v3-admin@attendx.test', now());
insert into public.profiles(id, full_name, email, role, status)
values(current_setting('attendx.v3_admin')::uuid, 'Sangam Admin', 'v3-admin@attendx.test', 'super_admin', 'approved');

insert into auth.users(id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data)
values
  (
    current_setting('attendx.v3_s1')::uuid,
    'student-30000000000040008000000000000002@id.attendx.invalid',
    now(),
    '{"attendx_student":true}'::jsonb,
    jsonb_build_object(
      'full_name', 'Kavya Shah',
      'enrollment', 'V301',
      'branch_id', current_setting('attendx.v3_branch')::uuid,
      'lab_group_id', current_setting('attendx.v3_group')::uuid
    )
  ),
  (
    current_setting('attendx.v3_s2')::uuid,
    'student-30000000000040008000000000000003@id.attendx.invalid',
    now(),
    '{"attendx_student":true}'::jsonb,
    jsonb_build_object(
      'full_name', 'Dev Patel',
      'enrollment', 'V302',
      'branch_id', current_setting('attendx.v3_branch')::uuid,
      'lab_group_id', current_setting('attendx.v3_group')::uuid
    )
  );

update public.profiles
set status = 'approved'
where id in (current_setting('attendx.v3_s1')::uuid, current_setting('attendx.v3_s2')::uuid);

-- Admin creates an official subject & official session on workday+1
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_admin'), true);
select set_config(
  'request.jwt.claims',
  jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_admin'), 'aal', 'aal2')::text,
  true
);
select set_config(
  'attendx.v3_admin_sub',
  public.admin_catalog('subjects', jsonb_build_object('name', 'Operating Systems', 'code', 'ADM301'))::text,
  true
);
select set_config(
  'attendx.v3_official_day',
  (
    select min(d)::text
    from generate_series(public.attendx_today() + 1, public.attendx_today() + 20, interval '1 day') g(d)
    where extract(isodow from d) <> 7
      and not exists(select 1 from public.official_holidays h where h.holiday_date = d::date and h.active)
  ),
  true
);
select public.admin_save_session(jsonb_build_object(
  'subject_id', current_setting('attendx.v3_admin_sub')::uuid,
  'kind', 'lecture',
  'local_date', current_setting('attendx.v3_official_day'),
  'start_time', '10:00',
  'end_time', '11:00',
  'location', 'Room 201',
  'branches', array[current_setting('attendx.v3_branch')::uuid]
));

-- 2. Student isolated Semesters 1..10, Subjects, Weekly & Single Sessions, End-Sem Auto-End, Admin Finality
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_s1'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_s1'), true);

select public.student_set_semester(jsonb_build_object(
  'semester_no', 4,
  'title', 'Semester 4',
  'starts_on', '2026-12-01'
));
select pg_temp.check_true(
  (public.student_workspace_overview(4, '2026-12-14'::date)->'semester'->>'effective_end_on') is null,
  'Semester can start without a known end date'
);

-- Student cannot override an official Admin subject code
do $$ begin
  begin
    perform public.student_save_subject(jsonb_build_object('semester_no', 4, 'name', 'Fake OS', 'code', 'ADM301'));
    raise exception 'Student overrode Admin subject';
  exception when raise_exception then
    if sqlerrm not like '%managed by Admin%' then raise; end if;
  end;
end $$;

select set_config(
  'attendx.v3_stu_sub',
  public.student_save_subject(jsonb_build_object('semester_no', 4, 'name', 'Algorithms', 'code', 'CS401'))::text,
  true
);

-- Sunday weekly slot is blocked
do $$ begin
  begin
    perform public.student_save_weekly_slot(jsonb_build_object(
      'semester_no', 4,
      'student_subject_id', current_setting('attendx.v3_stu_sub')::uuid,
      'weekday', 7,
      'start_time', '09:00',
      'end_time', '10:00'
    ));
    raise exception 'Sunday weekly class allowed';
  exception when raise_exception then
    if sqlerrm not like '%Monday to Saturday%' then raise; end if;
  end;
end $$;

-- Student cannot schedule on same time slot as Admin official session
do $$ begin
  begin
    perform public.student_save_session(jsonb_build_object(
      'semester_no', 4,
      'student_subject_id', current_setting('attendx.v3_stu_sub')::uuid,
      'local_date', current_setting('attendx.v3_official_day'),
      'start_time', '10:15',
      'end_time', '11:00',
      'location', 'Room 1'
    ));
    raise exception 'Student overlapped Admin session';
  exception when raise_exception then
    if sqlerrm not like '%Admin changes are final%' then raise; end if;
  end;
end $$;

-- Two classes on the SAME working day measure per-class attendance (1 present + 1 absent = 50%, total 2)
select set_config(
  'attendx.v3_cls1',
  public.student_save_session(jsonb_build_object(
    'semester_no', 4,
    'student_subject_id', current_setting('attendx.v3_stu_sub')::uuid,
    'local_date', current_setting('attendx.v3_workday'),
    'start_time', '08:00',
    'end_time', '09:00',
    'location', 'Room 301'
  ))::text,
  true
);
select set_config(
  'attendx.v3_cls2',
  public.student_save_session(jsonb_build_object(
    'semester_no', 4,
    'student_subject_id', current_setting('attendx.v3_stu_sub')::uuid,
    'local_date', current_setting('attendx.v3_workday'),
    'start_time', '09:00',
    'end_time', '10:00',
    'location', 'Room 301'
  ))::text,
  true
);
select set_config(
  'attendx.v3_cls_cancel',
  public.student_save_session(jsonb_build_object(
    'semester_no', 4,
    'student_subject_id', current_setting('attendx.v3_stu_sub')::uuid,
    'local_date', current_setting('attendx.v3_workday'),
    'start_time', '12:00',
    'end_time', '13:00',
    'location', 'Room 301'
  ))::text,
  true
);
select public.student_mark_personal_attendance(current_setting('attendx.v3_cls1')::uuid, 'present');
select public.student_mark_personal_attendance(current_setting('attendx.v3_cls2')::uuid, 'absent');
select public.student_mark_personal_attendance(current_setting('attendx.v3_cls_cancel')::uuid, 'absent');
select public.student_cancel_session(current_setting('attendx.v3_cls_cancel')::uuid, true, 'Faculty unavailable');

select pg_temp.check_true(
  (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'summary'->>'total')::int = 2
  and (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'summary'->>'attended')::int = 1
  and (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'summary'->>'missed')::int = 1,
  'Attendance percentage counts individual classes (not day-wise) and ignores cancelled classes'
);

-- Student 2 workspace is isolated from Student 1
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_s2'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_s2'), true);
select pg_temp.check_true(
  (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'summary'->>'total')::int = 0,
  'Peer student workspace is completely isolated'
);

-- Back to Student 1: Semester 5 starts reset to 0/0, and End-Sem exam sets last day = first_exam - 1
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_s1'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_s1'), true);
select pg_temp.check_true(
  (public.student_workspace_overview(5, current_setting('attendx.v3_workday')::date)->'summary'->>'total')::int = 0,
  'New semester resets attendance totals to 0'
);

select set_config(
  'attendx.v3_endsem',
  public.student_save_exam_period(jsonb_build_object(
    'semester_no', 4,
    'title', 'End Semester Exam',
    'exam_kind', 'end_sem',
    'starts_on', '2026-12-22',
    'ends_on', '2026-12-29'
  ))::text,
  true
);
select pg_temp.check_true(
  (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'semester'->>'effective_end_on') = '2026-12-21',
  'Last class day of semester is 1 day before first End-Sem exam'
);

-- Event day cancels attendance for that day
select public.student_save_event(jsonb_build_object(
  'semester_no', 4,
  'title', 'Annual Tech Fest',
  'event_date', current_setting('attendx.v3_workday'),
  'kind', 'event'
));
select pg_temp.check_true(
  (public.student_workspace_overview(4, current_setting('attendx.v3_workday')::date)->'summary'->>'total')::int = 0,
  'Non-festival college event day excludes classes from attendance'
);

-- Blank-title holiday defaults cleanly to 'Holiday' without requiring a reason, and semesters > 8 are rejected
select set_config(
  'attendx.v3_blank_hol',
  public.student_save_event(jsonb_build_object(
    'semester_no', 4,
    'title', '',
    'event_date', current_setting('attendx.v3_workday'),
    'kind', 'holiday'
  ))::text,
  true
);
select pg_temp.check_true(
  exists(select 1 from public.student_events where id = current_setting('attendx.v3_blank_hol')::uuid and title = 'Holiday'),
  'Marking a holiday without a reason defaults title to Holiday'
);
do $$
begin
  perform public.student_set_semester('{"semester_no": 9}'::jsonb);
  raise exception 'Semesters above 8 should be rejected';
exception when others then
  if sqlerrm not like '%between 1 and 8%' then raise; end if;
end $$;

-- One-time self-service semester change + Admin approval for further changes
select pg_temp.check_true(
  exists(select 1 from public.profiles where id = current_setting('attendx.v3_s1')::uuid and semester_no = 4 and semester_locked = true),
  'First semester change updates profile and locks further self-changes'
);
do $$
begin
  perform public.student_set_semester('{"semester_no": 5}'::jsonb);
  raise exception 'Second self-service semester change should be rejected';
exception when others then
  if sqlerrm not like '%Semester can only be changed once%' then raise; end if;
end $$;
select public.student_request_semester(5);
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_admin'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_admin'), true);
select public.admin_review_support(
  (select id from public.student_support_requests where student_id = current_setting('attendx.v3_s1')::uuid and kind = 'semester' and status = 'pending'),
  true
);
select pg_temp.check_true(
  exists(select 1 from public.profiles where id = current_setting('attendx.v3_s1')::uuid and semester_no = 5),
  'Admin approval updates student semester after one-time lock'
);
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_s1'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_s1'), true);

-- 3. 48-hour auto-approve deletion test
select set_config(
  'attendx.v3_del1',
  public.request_account_deletion('Testing grace period')::text,
  true
);
select pg_temp.check_true(
  exists(
    select 1 from public.account_deletion_requests
    where id = current_setting('attendx.v3_del1')::uuid
      and scheduled_delete_at > created_at + interval '47 hours'
      and scheduled_delete_at <= created_at + interval '48 hours 1 minute'
  ),
  'Deletion scheduled with 48-hour grace period'
);
select public.cancel_account_deletion();
select pg_temp.check_true(
  exists(select 1 from public.profiles where id = current_setting('attendx.v3_s1')::uuid and status = 'approved' and not maintenance_archived),
  'Cancelling within 48 hours preserves the student account'
);

-- Submit again on Student 2 and expire after 48h -> auto-approved deletion
select set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', current_setting('attendx.v3_s2'))::text, true);
select set_config('request.jwt.claim.sub', current_setting('attendx.v3_s2'), true);
select set_config('attendx.v3_del2', public.request_account_deletion('Graduating')::text, true);
reset role;
update public.account_deletion_requests
set scheduled_delete_at = now() - interval '1 minute'
where id = current_setting('attendx.v3_del2')::uuid;
select pg_temp.check_true(public.purge_expired_deletions() = 1, 'Expired 48-hour deletion auto-executes');
select pg_temp.check_true(
  exists(
    select 1 from public.profiles
    where id = current_setting('attendx.v3_s2')::uuid
      and maintenance_archived = true
      and full_name = 'Deleted Student'
  ) and exists(
    select 1 from public.account_deletion_requests
    where id = current_setting('attendx.v3_del2')::uuid
      and status = 'approved'
  ),
  'Auto-approved deletion anonymizes profile and marks request approved'
);

rollback;

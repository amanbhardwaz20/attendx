\set ON_ERROR_STOP on
begin;
create function pg_temp.check_true(assertion boolean, message text) returns void language plpgsql as $$
begin if assertion is distinct from true then raise exception '%',message; end if; end $$;
create function pg_temp.setting(key text) returns uuid language sql stable as $$
 select current_setting('attendx.test_'||key)::uuid
$$;
select pg_temp.check_true((select count(*)=7 from public.branches),'Seven branches');
select pg_temp.check_true((select count(*)=8 from public.lab_groups),'Eight groups');
select pg_temp.check_true((select count(*)=0 from public.branch_lab_groups),'No preconfigured branch to lab group mappings');
select pg_temp.check_true(not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='public' and c.relkind='r' and not c.relrowsecurity and c.relname in ('profiles','app_settings','branches','lab_groups','branch_lab_groups','subjects','subject_branches','lab_components','class_sessions','session_branches','session_lab_groups','session_cancellation_branches','session_cancellation_groups','session_roster','attendance','college_events','event_branches','event_lab_groups','announcements','announcement_targets','notifications','push_devices','push_outbox','admin_audit_logs','registration_requests')),'Application tables enable RLS');

select set_config('attendx.test_admin','11111111-1111-4111-8111-111111111111',true);
select set_config('attendx.test_alex','22222222-2222-4222-8222-222222222222',true);
select set_config('attendx.test_bea','33333333-3333-4333-8333-333333333333',true);
select set_config('attendx.test_cy','44444444-4444-4444-8444-444444444444',true);
select set_config('attendx.test_later','55555555-5555-4555-8555-555555555555',true);
select set_config('attendx.test_cse',(select id::text from public.branches where name='CSE 2'),true);
select set_config('attendx.test_it',(select id::text from public.branches where name='IT'),true);
select set_config('attendx.test_ece',(select id::text from public.branches where name='ECE'),true);
select set_config('attendx.test_lg1',(select id::text from public.lab_groups where name='LG1'),true);
select set_config('attendx.test_lg2',(select id::text from public.lab_groups where name='LG2'),true);

insert into auth.users(id,email,raw_user_meta_data,email_confirmed_at) values
 (pg_temp.setting('admin'),'owner@example.edu','{}',now());
insert into public.profiles(id,full_name,email,role,status) values
 (pg_temp.setting('admin'),'Sangam','owner@example.edu','super_admin','approved');

-- GoTrue sets provider metadata on INSERT, then updates app metadata and confirmation.
set local role service_role;
select public.reserve_student_registration('student-00000000000000000000000000000001@id.attendx.invalid');
reset role;
insert into auth.users(id,email,raw_user_meta_data,email_confirmed_at,raw_app_meta_data) values
 (pg_temp.setting('alex'),'student-00000000000000000000000000000001@id.attendx.invalid',jsonb_build_object('full_name','Alex One','enrollment','EN01','branch_id',pg_temp.setting('cse'),'lab_group_id',pg_temp.setting('lg1'),'role','super_admin'),null,'{"provider":"email","providers":["email"]}'),
 (pg_temp.setting('bea'),'student-00000000000000000000000000000002@id.attendx.invalid',jsonb_build_object('full_name','Bea Two','enrollment','EN02','branch_id',pg_temp.setting('it'),'lab_group_id',pg_temp.setting('lg2')),now(),'{"attendx_student":true}'),
 (pg_temp.setting('cy'),'student-00000000000000000000000000000003@id.attendx.invalid',jsonb_build_object('full_name','Cy Three','enrollment','EN03','branch_id',pg_temp.setting('ece'),'lab_group_id',pg_temp.setting('lg1')),now(),'{"attendx_student":true}'),
 (pg_temp.setting('later'),'student-00000000000000000000000000000004@id.attendx.invalid',jsonb_build_object('full_name','Late Registrant','enrollment','EN04','branch_id',pg_temp.setting('it'),'lab_group_id',pg_temp.setting('lg2')),null,'{"attendx_student":true}');
update auth.users set raw_app_meta_data='{"provider":"email","providers":["email"],"attendx_student":true}', email_confirmed_at=now()
 where id=pg_temp.setting('alex');
select pg_temp.check_true((select status='pending' from public.registration_requests where student_id=pg_temp.setting('alex')),'Hosted Auth insert created a pending request');
select pg_temp.check_true(not exists(select 1 from attendx.student_registration_reservations),'Hosted Auth insert consumed its reservation');

do $$
begin
 begin
  insert into auth.users(id,email,raw_user_meta_data,email_confirmed_at,raw_app_meta_data)
  values(gen_random_uuid(),'student-00000000000000000000000000000005@id.attendx.invalid',jsonb_build_object('full_name','Duplicate Enrollment','enrollment','en01','branch_id',pg_temp.setting('cse'),'lab_group_id',pg_temp.setting('lg1')),now(),'{"attendx_student":true}');
  raise exception 'Duplicate enrollment was accepted';
 exception when unique_violation then null; end;
end $$;

select pg_temp.check_true((select banned_until>now() from auth.users where id=pg_temp.setting('alex')),'Pending account is blocked by Auth');
select pg_temp.check_true((select count(*)=4 from public.notifications where category='approval_request' and student_id=pg_temp.setting('admin')),'New applications notify the administrator');

do $$
begin
 begin
  insert into auth.users(id,email,raw_app_meta_data) values
   (gen_random_uuid(),'student-00000000000000000000000000000007@id.attendx.invalid','{"provider":"email"}');
  raise exception 'Unreserved identity was accepted' using errcode='check_violation';
 exception when raise_exception then
  if sqlerrm<>'Submit student registrations through AttendX' then raise; end if;
 end;
end $$;

set local role service_role;
select pg_temp.check_true(public.student_auth_identity('EN01') is null,'Pending ID cannot enter the password grant');
select pg_temp.check_true(public.allow_student_auth('login',repeat('a',64)),'Controlled sign-in allowed');
reset role;

set local role anon;
do $$ begin
 begin
  perform public.reserve_student_registration('student-00000000000000000000000000000007@id.attendx.invalid');
  raise exception 'Anonymous registration reservation was allowed';
 exception when insufficient_privilege then null; end;
end $$;
select pg_temp.check_true((select count(*)=7 from public.branches),'Anon catalog');
select pg_temp.check_true(public.registration_policy() ? 'approval_required','Public registration policy');
do $$ begin
 begin perform id from public.profiles; raise exception 'Anonymous profile read was allowed'; exception when insufficient_privilege then null; end;
 begin perform public.mark_attendance(gen_random_uuid()); raise exception 'Anonymous mark was allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select count(*)=1 from public.profiles),'Student sees only own profile');
select pg_temp.check_true((select role='student' and status='pending' from public.profiles),'Signup ignores role and requires approval');
do $$ begin
 begin update public.profiles set role='super_admin' where id=auth.uid(); raise exception 'Profile role update was allowed'; exception when insufficient_privilege then null; end;
 begin perform public.admin_summary(); raise exception 'Student accessed admin summary'; exception when insufficient_privilege then null; end;
 begin perform public.student_overview(current_date); raise exception 'Unapproved student opened overview'; exception when insufficient_privilege then null; end;
 begin perform public.admin_approval_queue(); raise exception 'Student opened approvals'; exception when insufficient_privilege then null; end;
 perform pg_temp.check_true(not exists(select 1 from public.admin_inbox_signal),'Student does not see inbox signal');
 begin update public.admin_inbox_signal set changed_at=clock_timestamp(); raise exception 'Student could update inbox signal'; exception when insufficient_privilege then null; end;
 begin perform public.student_auth_identity('EN01'); raise exception 'Student resolved internal login identity'; exception when insufficient_privilege then null; end;
 begin perform public.admin_publish('{}'); raise exception 'Student accessed publishing'; exception when insufficient_privilege then null; end;
 begin perform public.admin_correct(gen_random_uuid(),auth.uid(),'present','No permission'); raise exception 'Student corrected attendance'; exception when insufficient_privilege then null; end;
 begin perform public.claim_push(1); raise exception 'Student claimed push job'; exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select pg_temp.check_true(public.is_admin(),'Owner has administrative access');
select pg_temp.check_true((public.admin_approval_queue()->>'pending')::int=4,'Administrator sees the populated queue');
select public.admin_settings('{"timezone":"Asia/Kolkata","threshold_bps":7500,"approval_required":true,"email_domain":"example.edu","mark_before":5,"mark_after":0}');
select public.admin_decide(pg_temp.setting('alex'),'approved');
select public.admin_decide(pg_temp.setting('bea'),'approved');
select public.admin_decide(pg_temp.setting('cy'),'approved');
select public.admin_mapping(pg_temp.setting('cse'),array[pg_temp.setting('lg1'),pg_temp.setting('lg2')]);
select public.admin_mapping(pg_temp.setting('it'),array[pg_temp.setting('lg2')]);
select pg_temp.check_true((select count(*)=3 from public.branch_lab_groups),'Configurable many-to-many branch mapping');
select set_config('attendx.test_subject',public.admin_catalog('subjects','{"name":"Test subject","code":"TS101"}')::text,true);
select set_config('attendx.test_lab',public.admin_catalog('subjects','{"name":"Test lab","code":"LB101","is_lab":true,"policy":"weighted_components"}')::text,true);
select set_config('attendx.test_component',public.admin_catalog('lab_components',
 jsonb_build_object('name','Accounts Lab','subject_id',pg_temp.setting('lab'),'weight',3))::text,true);
-- V9 catalog backups preserve semester assignments and the exact file uses raw JSON text.
select set_config('attendx.test_backup_term',public.admin_save_semester(jsonb_build_object(
 'title','Backup fixture','starts_on',public.attendx_today()+320,'ends_on',public.attendx_today()+325,
 'subjects',array[pg_temp.setting('subject')]))::text,true);
select public.admin_backup_and_reset('subjects');
select pg_temp.check_true(not exists(select 1 from public.semester_subjects where semester_id=pg_temp.setting('backup_term')),'Catalog reset clears term assignments');
select pg_temp.check_true((public.admin_recovery_dashboard()->'sections'->'subjects'->>'has_saved_backup')::boolean,'Recovery dashboard shows saved subject backup');
select public.admin_restore_backup_text('subjects',public.admin_export_backup_text('subjects',true));
select pg_temp.check_true(exists(select 1 from public.semester_subjects
 where semester_id=pg_temp.setting('backup_term') and subject_id=pg_temp.setting('subject')),'Restoring subject backups recovers semester assignments');
select public.admin_delete_semester(pg_temp.setting('backup_term'));

select set_config(
 'attendx.test_day',
 (
  select min(d)::text
  from generate_series(
   (now() at time zone 'Asia/Kolkata')::date + 7,
   (now() at time zone 'Asia/Kolkata')::date + 21,
   interval '1 day'
  ) g(d)
  where extract(isodow from d) <> 7
    and not exists(select 1 from public.official_holidays h where h.holiday_date = d::date and h.active)
 ),
 true
);
select set_config('attendx.test_combined',public.admin_save_session(jsonb_build_object(
 'subject_id',pg_temp.setting('subject'),'kind','lecture','local_date',current_setting('attendx.test_day'),
 'start_time','10:00','end_time','11:00','location','Lecture Theatre',
 'branches',array[pg_temp.setting('cse'),pg_temp.setting('it')]))::text,true);
select set_config('attendx.test_lab_session',public.admin_save_session(jsonb_build_object(
 'subject_id',pg_temp.setting('lab'),'component_id',pg_temp.setting('component'),'kind','lab','local_date',current_setting('attendx.test_day'),
 'start_time','11:00','end_time','12:00','location','Lab 1','lab_groups',array[pg_temp.setting('lg1')],
 'branches',array[pg_temp.setting('cse'),pg_temp.setting('it')]))::text,true);
select pg_temp.check_true((select count(*)=2 from public.session_roster where session_id=pg_temp.setting('combined')),'Shared session has two eligible students');
select pg_temp.check_true((select count(*)=1 from public.session_roster where session_id=pg_temp.setting('lab_session')),'Lab group and branch must both match');
do $$ begin
 begin
  perform public.admin_save_session(jsonb_build_object(
   'subject_id',pg_temp.setting('subject'),'kind','lecture','local_date',current_setting('attendx.test_day'),
   'start_time','10:30','end_time','11:30','location','Lecture Theatre','branches',array[pg_temp.setting('it')]));
  raise exception 'Expected timetable overlap rejection' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Timetable overlap%' then raise; end if;
 end;
end $$;

select set_config('attendx.test_cancelled',public.admin_save_session(jsonb_build_object(
 'subject_id',pg_temp.setting('subject'),'kind','lecture','local_date',current_setting('attendx.test_day'),
 'start_time','13:00','end_time','14:00','location','Lecture Theatre',
 'branches',array[pg_temp.setting('cse'),pg_temp.setting('it')]))::text,true);
select public.admin_cancel_sessions(array[pg_temp.setting('cancelled')],null,'{}','{}','Room maintenance');
select set_config('attendx.test_partial',public.admin_save_session(jsonb_build_object(
 'subject_id',pg_temp.setting('subject'),'kind','lecture','local_date',current_setting('attendx.test_day'),
 'start_time','14:00','end_time','15:00','location','Lecture Theatre',
 'branches',array[pg_temp.setting('cse'),pg_temp.setting('it')]))::text,true);
select public.admin_cancel_sessions(array[pg_temp.setting('partial')],null,array[pg_temp.setting('it')],'{}','Branch activity');
select set_config('attendx.test_holiday',public.admin_holiday(jsonb_build_object(
 'title','Lab closure','event_date',current_setting('attendx.test_day'),'lab_groups',array[pg_temp.setting('lg1')]))::text,true);
select pg_temp.check_true((select exclusion='holiday' from public.session_roster where session_id=pg_temp.setting('lab_session')),'Scoped holiday snapshot');
select public.admin_remove_holiday(pg_temp.setting('holiday'));
select pg_temp.check_true((select exclusion is null from public.session_roster where session_id=pg_temp.setting('lab_session')),'Holiday withdrawal restores eligible session');
select set_config('attendx.test_lab_holiday',public.admin_holiday(jsonb_build_object(
 'title','Branch holiday','event_date',current_setting('attendx.test_day'),'branches',array[pg_temp.setting('ece')]))::text,true);

select public.admin_decide(pg_temp.setting('later'),'approved');
reset role;
select pg_temp.check_true((select email_confirmed_at is not null and banned_until is null
 from auth.users where id=pg_temp.setting('later')),'Approval completes Auth setup without email');
set local role service_role;
select pg_temp.check_true(public.student_auth_identity('en01') like 'student-%@id.attendx.invalid','Approved ID resolves independent of casing');
reset role;
select pg_temp.check_true((select exclusion='cancelled' from public.session_roster where session_id=pg_temp.setting('partial')
 and student_id=pg_temp.setting('later')),'A future registrant inherits scoped cancellation');

set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('cy')::text,true);
select pg_temp.check_true((select count(*)=0 from public.class_sessions),'Ineligible branch cannot read session');
select pg_temp.check_true((select count(*)=1 from public.college_events),'Holiday targets eligible branch');
do $$ begin
 begin perform public.mark_attendance(pg_temp.setting('combined')); raise exception 'Ineligible student marked session'; exception when insufficient_privilege then null; end;
end $$;

reset role;
-- Simulate the clock advancing without writing any attendance.
update public.class_sessions set local_date=attendx.college_day(),
 starts_at=now()+interval '10 minutes',ends_at=now()+interval '20 minutes',
 opens_at=now()+interval '5 minutes',closes_at=now()+interval '20 minutes'
 where id=pg_temp.setting('combined');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select attendance_status='pending' and not counted from public.attendance_history where session_id=pg_temp.setting('combined')),'Unrecorded scheduled session is pending');
select pg_temp.check_true((select attendance_status='cancelled' and not counted from public.attendance_history where session_id=pg_temp.setting('cancelled')),'Cancelled session is excluded');
select pg_temp.check_true(public.mark_attendance(pg_temp.setting('combined'))=public.mark_attendance(pg_temp.setting('combined')),'Duplicate marks are idempotent');
select pg_temp.check_true((select count(*)=1 from public.attendance),'Single attendance record for repeated marking');
select public.student_set_attendance(pg_temp.setting('combined'),'absent');
select pg_temp.check_true((select status='absent' from public.attendance),'A student can undo a present mark on the class date');
select public.student_set_attendance(pg_temp.setting('combined'),'present');

-- V21 self edits must never displace an administrator's correction.
savepoint v21_marks;
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_correct(pg_temp.setting('combined'),pg_temp.setting('alex'),'absent','Checked register');
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select not can_mark from public.attendance_history where session_id=pg_temp.setting('combined')),'Hide editing after a correction');
do $$ begin
 begin perform public.mark_attendance(pg_temp.setting('combined')); raise exception 'Correction overwritten';
 exception when raise_exception then if sqlerrm not like 'This mark was corrected%' then raise; end if; end;
end $$;
select pg_temp.check_true((select status='absent' and correction_reason='Checked register' from public.attendance where session_id=pg_temp.setting('combined')),'Keep the correction reason');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_cancel_with_credit(array[pg_temp.setting('combined')],'Approved event');
reset role;
update public.class_sessions set local_date=attendx.college_day()-1 where id=pg_temp.setting('combined');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
do $$ begin
 begin perform public.student_attendance_request(pg_temp.setting('combined'),'absent','Correction of credit'); raise exception 'Credited class request accepted';
 exception when raise_exception then if sqlerrm not like 'Corrections can be requested%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_correct(pg_temp.setting('combined'),pg_temp.setting('alex'),'absent','Verified exception');
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select attendance_credited and attendance_status='absent' and counted from public.attendance_history where session_id=pg_temp.setting('combined')),'Admin overrides are reported accurately');
rollback to v21_marks;
do $$ begin
 begin
  insert into public.attendance(session_id,student_id,status,recorded_by)
  values(pg_temp.setting('combined'),pg_temp.setting('bea'),'present',auth.uid());
  raise exception 'Student wrote another student attendance'; exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub',pg_temp.setting('bea')::text,true);
select pg_temp.check_true((select count(*)=0 from public.attendance),'Another student cannot read a present mark');
select pg_temp.check_true((select count(*)=0 from public.attendance_history where student_id=pg_temp.setting('alex')),'History enforces underlying RLS');

reset role;
update public.class_sessions set local_date=attendx.college_day()-1, starts_at=now()-interval '1 hour',
 opens_at=now()-interval '2 hours',ends_at=now()-interval '2 minutes',closes_at=now()-interval '2 minutes'
 where id = pg_temp.setting('combined');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_finalize(pg_temp.setting('combined'));
select pg_temp.check_true((select count(*)=2 from public.attendance where session_id=pg_temp.setting('combined') and status='absent'),'Finalization creates explicit missing absences');
select set_config('request.jwt.claim.sub',pg_temp.setting('bea')::text,true);
do $$ begin
 begin
  perform public.student_attendance_request(pg_temp.setting('combined'),'absent','Same mark should fail');
  raise exception 'Unexpected accepted correction';
 exception when raise_exception then
  if sqlerrm not like 'Attendance is already marked absent.%' then raise; end if;
 end;
 begin
  perform public.admin_support_dashboard();
  raise exception 'Student read the admin support dashboard';
 exception when insufficient_privilege then null; end;
end $$;
select public.student_attendance_request(pg_temp.setting('combined'),'present','Verified on paper roster');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select pg_temp.check_true((select recorded_status='absent' from public.attendance_correction_requests where student_id=pg_temp.setting('bea')),'Corrections capture the mark at submission');
select pg_temp.check_true(
 exists(select 1 from jsonb_array_elements(public.admin_support_dashboard()->'attendance') item
  where item->>'recorded_status'='absent' and item->>'current_status'='absent'
   and item->>'desired_status'='present' and length(item->>'college_id')>0
   and length(item->>'class_branch')>0 and length(item->>'subject_code')>0),
 'Admin support shows the current and requested mark with student and class details');
select public.admin_review_attendance((select id from public.attendance_correction_requests where student_id=pg_temp.setting('bea')),true);
select set_config('request.jwt.claim.sub',pg_temp.setting('bea')::text,true);
do $$ begin
 begin
  perform public.student_attendance_request(pg_temp.setting('combined'),'present','Same present mark');
  raise exception 'Unexpected accepted correction';
 exception when raise_exception then
  if sqlerrm not like 'Attendance is already marked present.%' then raise; end if;
 end;
end $$;
select public.student_attendance_request(pg_temp.setting('combined'),'absent','A valid opposite mark');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_review_attendance(
 (select id from public.attendance_correction_requests where student_id=pg_temp.setting('bea') and status='pending'),
 false);

select pg_temp.check_true((select count(*)=0 from public.attendance_correction_requests where status='pending'),'Resolved attendance requests leave the pending queue');
select pg_temp.check_true((select count(*)>0 from public.admin_audit_logs where entity='attendance' and action='UPDATE'),'Correction audit');
select pg_temp.check_true((select count(*)=1 from public.admin_report('combined',public.attendx_today()-1,public.attendx_today()-1)),'Combined class aggregates as one group');
select pg_temp.check_true((public.admin_summary()->>'total')::int=3,'Admin denominator excludes cancelled and pending sessions');
select public.admin_assign_student(pg_temp.setting('bea'),pg_temp.setting('cse'),pg_temp.setting('lg1'));
select pg_temp.check_true((select branch_id=pg_temp.setting('it') from public.session_roster where session_id=pg_temp.setting('combined') and student_id=pg_temp.setting('bea')),'Transfers preserve historical class rosters');
select public.admin_publish(jsonb_build_object('title','ECE only','body','Private group message','branches',array[pg_temp.setting('ece')]));
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((public.student_summary()->>'total')::int=1 and (public.student_summary()->>'attended')::int=1,'Student summary counts own conducted sessions');
select pg_temp.check_true((public.student_overview(public.attendx_today()-1)->'summary'->>'total')::int=1,'Approved student dashboard loads its own totals');
select pg_temp.check_true((select count(distinct student_id)=1 and bool_and(student_id=auth.uid())
 from public.student_history(public.attendx_today()-1,public.attendx_today()-1)),'Student history returns only caller records');
select pg_temp.check_true((select count(*)=0 from public.announcements),'Announcement audience enforced');
select pg_temp.check_true((select count(*)=0 from public.notifications),'Automatic messages are kept out of student inboxes');
do $$ begin
 begin perform public.admin_export_section('attendance'); raise exception 'Student exported admin backup';
 exception when insufficient_privilege then null; end;
end $$;
select pg_temp.check_true((select count(*)=0 from public.admin_audit_logs),'Students cannot read the audit trail');
do $$ begin
 begin
  perform public.mark_attendance(pg_temp.setting('lab_session'));
  raise exception 'Marking was allowed before the window opened' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'You can change attendance on the class date%' then raise; end if;
 end;
end $$;
select public.register_push(repeat('a',40));
select set_config('request.jwt.claim.sub',pg_temp.setting('cy')::text,true);
select pg_temp.check_true((select count(*)=1 from public.announcements),'Targeted announcement visible');
select pg_temp.check_true((select count(*)=1 from public.notifications where category='announcement'),'Targeted notification delivered');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_publish(jsonb_build_object('title','CSE notice','body','Test the push queue','branches',array[pg_temp.setting('cse')]));
select set_config('attendx.test_delete_subject',public.admin_catalog('subjects','{"name":"Unused subject","code":"TMP101"}')::text,true);
select set_config('attendx.test_delete_session',public.admin_save_session(jsonb_build_object(
 'subject_id',pg_temp.setting('delete_subject'),'kind','lecture','local_date',current_setting('attendx.test_day'),
 'start_time','16:00','end_time','17:00','location','Room 1','branches',array[pg_temp.setting('cse')]))::text,true);
select pg_temp.check_true(public.admin_remove_session(pg_temp.setting('delete_session'))='deleted','Future session can be deleted');
select pg_temp.check_true(public.admin_remove_subject(pg_temp.setting('delete_subject'))='deleted','Unused subject can be deleted');
select pg_temp.check_true(public.admin_remove_subject(pg_temp.setting('subject'))='archived','Subject with records is archived');
select pg_temp.check_true((select count(*)=3 from public.attendance where session_id=pg_temp.setting('combined')),'Attendance survives archiving');
do $$ begin
 begin perform public.admin_remove_session(pg_temp.setting('combined'));
  raise exception 'Recorded session was deleted' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Only unchanged future sessions%' then raise; end if;
 end;
end $$;

do $$
declare backup jsonb; saved_subjects jsonb; saved_timetable jsonb;
begin
 backup:=public.admin_export_section('attendance');
 perform public.admin_reset_section(backup,'RESET ATTENDANCE');
 perform pg_temp.check_true(not exists(select 1 from public.attendance),'Attendance reset removes marks');
 begin
  perform public.admin_restore_section(backup||'{"modified": true}'::jsonb);
  raise exception 'Modified backup restored' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Choose the original backup%' then raise; end if;
 end;
 perform public.admin_restore_section(backup);
 perform pg_temp.check_true(public.admin_export_section('attendance')=backup,'Attendance backup round trips');
 backup:=public.admin_export_section('students');
 perform public.admin_reset_section(backup,'RESET STUDENTS');
 perform pg_temp.check_true((select bool_and(maintenance_archived and status='rejected') from public.profiles where role='student'),'Student reset archives access');
 perform public.admin_restore_section(backup);
 perform pg_temp.check_true(public.admin_export_section('students')=backup,'Student access and bans round trip');
 backup:=public.admin_export_section('holidays');
 perform public.admin_reset_section(backup,'RESET HOLIDAYS');
 perform pg_temp.check_true(not exists(select 1 from public.college_events),'Holiday reset removes event rows');
 perform public.admin_restore_section(backup);
 perform pg_temp.check_true(public.admin_export_section('holidays')=backup,'Holiday backup round trips');
 saved_timetable:=public.admin_export_section('timetable');
 saved_subjects:=public.admin_export_section('subjects');
 perform public.admin_reset_section(saved_timetable,'RESET TIMETABLE');
 perform pg_temp.check_true(not exists(select 1 from public.class_sessions),'Timetable reset removes dated classes');
 perform public.admin_reset_section(saved_subjects,'RESET SUBJECTS');
 perform pg_temp.check_true(not exists(select 1 from public.subjects),'Subject reset removes the catalog');
 perform public.admin_restore_section(saved_subjects);
 perform public.admin_restore_section(saved_timetable);
 perform pg_temp.check_true(public.admin_export_section('subjects')=saved_subjects,'Subject backup round trips');
 perform pg_temp.check_true(public.admin_export_section('timetable')=saved_timetable,'Timetable and linked records round trip');
end $$;

-- Simple recovery is protected by the existing administrator boundary.
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
do $$ begin
 begin perform public.admin_recovery_status(); raise exception 'Student read recovery status';
 exception when insufficient_privilege then null; end;
 begin perform public.admin_backup_and_reset('attendance'); raise exception 'Student reset attendance';
 exception when insufficient_privilege then null; end;
 begin perform public.admin_restore_session(pg_temp.setting('cancelled')); raise exception 'Student restored a class';
 exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
do $$
declare original jsonb:=public.admin_export_section('attendance');
begin
 perform public.admin_backup_and_reset('attendance');
 perform pg_temp.check_true(public.admin_saved_backup('attendance')=original,'Reset stores the original backup');
 perform pg_temp.check_true((public.admin_recovery_status()->'attendance'->>'has_saved_backup')::boolean,'Recovery status exposes the saved backup state');
 perform public.admin_restore_saved_section('attendance');
 perform pg_temp.check_true(public.admin_export_section('attendance')=original,'Undo reset restores all records');
 perform pg_temp.check_true(not (public.admin_recovery_status() ? 'attendance'),'Undo reset closes the recovery entry');
end $$;
select public.admin_restore_session(pg_temp.setting('cancelled'));
select pg_temp.check_true((select state='scheduled' from public.class_sessions where id=pg_temp.setting('cancelled')),'Whole-class cancellation is reversible');
select public.admin_archive_session(pg_temp.setting('cancelled'));
select pg_temp.check_true((select removed_at is not null from public.class_sessions where id=pg_temp.setting('cancelled')),'Removing a class reserves its original record');
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true(not exists(select 1 from public.attendance_history where session_id=pg_temp.setting('cancelled')),'Removed classes are hidden for students');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_restore_session(pg_temp.setting('cancelled'));
select pg_temp.check_true((select removed_at is null from public.class_sessions where id=pg_temp.setting('cancelled')),'Removed class is restored');
select public.admin_restore_session(pg_temp.setting('partial'));
select pg_temp.check_true(not exists(select 1 from public.session_cancellation_branches where session_id=pg_temp.setting('partial')),'Audience cancellation is reversible');
select public.admin_set_catalog_active('subjects',pg_temp.setting('subject'),true);
select pg_temp.check_true((select active from public.subjects where id=pg_temp.setting('subject')),'An archived catalog record can be reactivated');
select public.admin_correct(pg_temp.setting('combined'),pg_temp.setting('alex'),'absent','Fixture correction that needs to be undone');
select public.admin_undo_attendance_change((select max(id) from public.admin_audit_logs where entity='attendance' and action='UPDATE'));
select pg_temp.check_true((select status='present' from public.attendance where session_id=pg_temp.setting('combined') and student_id=pg_temp.setting('alex')),'Latest attendance correction undoes to its previous mark');
select public.admin_weekly_slot(jsonb_build_object(
 'subject_id',pg_temp.setting('subject'),'kind','lecture','starts_on',current_setting('attendx.test_day'),
 'start_time','22:15','end_time','22:45','location','Room 1','branches',array[pg_temp.setting('cse'),pg_temp.setting('it')]));
select pg_temp.check_true((select count(*)>=4 from public.class_sessions s
 where s.weekly_slot_id is not null and (select count(*) from public.session_branches b where b.session_id=s.id)=2),'Recurring combined classes include both branches on each date');

-- An expired recovery cannot be downloaded or restored through the API.
select public.admin_backup_and_reset('attendance');
select pg_temp.check_true((public.admin_recovery_status()->'attendance'->>'expires_at')::timestamptz -
 (public.admin_recovery_status()->'attendance'->>'saved_at')::timestamptz=interval '24 hours','Recovery lasts exactly 24 hours');
select set_config('attendx.test_backup',public.admin_saved_backup('attendance')::text,true);
reset role;
update attendx.section_resets set expires_at=clock_timestamp()-interval '1 second' where section='attendance';
set local role authenticated;
select pg_temp.check_true(not (public.admin_recovery_status() ? 'attendance'),'Expired reset disappears from recovery UI');
do $$ begin
 begin perform public.admin_restore_section(current_setting('attendx.test_backup')::jsonb);
  raise exception 'Expired backup restored from a file' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'The 24-hour recovery window%' then raise; end if;
 end;
 begin perform public.admin_saved_backup('attendance');
  raise exception 'Expired backup was downloadable' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'No backup is available%' then raise; end if;
 end;
end $$;
reset role;
select pg_temp.check_true(attendx.purge_expired_recovery()=1,'Expired backup permanently removed from the recovery table');
select pg_temp.check_true(not exists(select 1 from attendx.section_resets where section='attendance'),'No payload or receipt remains after cleanup');
set local role authenticated;
select public.admin_backup_and_reset('attendance');
select public.admin_restore_saved_section('attendance');

-- Campus exams suppress only the sessions without an explicit attendance override.
select set_config('attendx.test_exam',public.admin_exam_period(jsonb_build_object(
 'title','Midterm exams','starts_on',public.attendx_today(),'ends_on',public.attendx_today()+2,'details','Bring your college ID'))::text,true);
reset role;
update public.class_sessions set local_date=attendx.college_day(),starts_at=now()-interval '2 hours',
 ends_at=now()-interval '1 hour',opens_at=now()-interval '3 hours',closes_at=now()-interval '1 hour'
 where id in (pg_temp.setting('cancelled'),pg_temp.setting('partial'));
set local role authenticated;
select public.admin_exam_class_attendance(pg_temp.setting('partial'),true);
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select title='Midterm exams' from public.exam_periods where id=pg_temp.setting('exam')),'Approved students can see exams');
select pg_temp.check_true((select exam_excluded and not can_mark and not counted from public.attendance_history
 where session_id=pg_temp.setting('cancelled')),'Normal class is excluded during exams');
select pg_temp.check_true((select not exam_excluded and can_mark from public.attendance_history
 where session_id=pg_temp.setting('partial')),'Explicit exam-day class can be marked');
do $$ begin
 begin perform public.student_set_attendance(pg_temp.setting('cancelled'),'absent');
  raise exception 'Normal class accepted an exam-day mark' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Attendance is paused for this class%' then raise; end if;
 end;
 begin perform public.admin_exam_period('{}'); raise exception 'Student created an exam';
 exception when insufficient_privilege then null; end;
end $$;
select public.student_set_attendance(pg_temp.setting('partial'),'present');
select pg_temp.check_true((public.student_summary(public.attendx_today(),public.attendx_today())->>'total')::int=1,'Only the override session contributes to the exam-day denominator');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select pg_temp.check_true((select sum(total)=1 from public.admin_report('subject',public.attendx_today(),public.attendx_today())),'Admin report uses the same exam exclusions');
select public.admin_exam_period(jsonb_build_object('id',pg_temp.setting('exam'),'title','Midterm exams',
 'starts_on',public.attendx_today(),'ends_on',public.attendx_today()+2,'active',false));
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select can_mark and not exam_excluded from public.attendance_history
 where session_id=pg_temp.setting('cancelled')),'Withdrawing exam dates restores regular attendance rules');
select pg_temp.check_true(not exists(select 1 from public.exam_periods where id=pg_temp.setting('exam')),'Withdrawn exams are hidden from students');

select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select set_config('attendx.test_plan',(select id::text from public.weekly_slots where payload->>'start_time'='22:15'),true);
select public.admin_set_weekly_end(pg_temp.setting('plan'),current_setting('attendx.test_day')::date);
select public.admin_refresh_weekly();
select pg_temp.check_true((select count(*)=1 from public.class_sessions where weekly_slot_id=pg_temp.setting('plan')),'Weekly schedule ends after the chosen week');

select set_config('attendx.test_planned_exam',public.admin_exam_period(jsonb_build_object(
 'title','Final exam day','starts_on',current_setting('attendx.test_day'),'ends_on',current_setting('attendx.test_day')))::text,true);
select public.admin_exam_paper(jsonb_build_object('period_id',pg_temp.setting('planned_exam'),
 'exam_date',current_setting('attendx.test_day'),'subject_id',pg_temp.setting('subject')));
select pg_temp.check_true(public.admin_copy_exam_weekday(
 extract(isodow from current_setting('attendx.test_day')::date)::int,current_setting('attendx.test_day')::date)=1,
 'Copying the original weekday reuses its exact session as an exam-day attendance class');
select pg_temp.check_true(public.admin_copy_exam_weekday(
 extract(isodow from current_setting('attendx.test_day')::date)::int,current_setting('attendx.test_day')::date)=0,
 'Repeating the same exam-day copy is idempotent');
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select count(*)=1 from public.exam_papers where period_id=pg_temp.setting('planned_exam')),'Students can see published subject exams');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_delete_exam(pg_temp.setting('planned_exam'));
select pg_temp.check_true(not exists(select 1 from public.exam_papers where period_id=pg_temp.setting('planned_exam')),'Deleting a future period removes its papers');

select set_config('attendx.test_term',public.admin_save_semester(jsonb_build_object(
 'title','First semester','starts_on',public.attendx_today()-35,'ends_on',public.attendx_today()-1,'subjects',array[pg_temp.setting('subject')]))::text,true);
select public.admin_correct(pg_temp.setting('combined'),pg_temp.setting('alex'),'present','Verified before semester wrap-up');
select public.admin_close_semester(pg_temp.setting('term'));
reset role;
select pg_temp.check_true(exists(select from attendx.final_links where term=pg_temp.setting('term')),'Finalization freezes the linked subject roster');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select (report->>'attended')::int=1 from public.semester_recaps where semester_id=pg_temp.setting('term')),'Each student sees only their own finalized semester totals');
do $$ begin
 begin perform public.admin_close_semester(pg_temp.setting('term')); raise exception 'Student closed a semester';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_save_semester(jsonb_build_object('title','Second semester','starts_on',public.attendx_today(),'ends_on',public.attendx_today()+90));
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((public.student_summary()->>'attended')::int=1,'New semester totals exclude prior-term marks');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
do $$ begin
 begin perform public.admin_correct(pg_temp.setting('combined'),pg_temp.setting('alex'),'absent','This attempt must not change a closed semester');
  raise exception 'Finalized marks were changed' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Finalized semester records%' then raise; end if;
 end;
end $$;
select public.admin_backup_and_reset('attendance');
select pg_temp.check_true(exists(select 1 from public.attendance where session_id=pg_temp.setting('combined')),'Attendance reset preserves a finalized semester');
select public.admin_restore_saved_section('attendance');

-- V8 semester scopes, expiring recaps, paper audiences and credited cancellations.
select set_config('attendx.test_draft_term',public.admin_save_semester(jsonb_build_object(
 'title','Draft semester','starts_on',public.attendx_today()+100,'ends_on',public.attendx_today()+150))::text,true);
select public.admin_save_semester(jsonb_build_object('id',pg_temp.setting('draft_term'),'title','Draft semester',
 'starts_on',public.attendx_today()+101,'ends_on',public.attendx_today()+150));
select pg_temp.check_true((select starts_on=public.attendx_today()+101 from public.semesters where id=pg_temp.setting('draft_term')),'Unused semester start date can move');
select public.admin_delete_semester(pg_temp.setting('draft_term'));
select pg_temp.check_true(not exists(select 1 from public.semesters where id=pg_temp.setting('draft_term')),'An empty semester can be deleted');
do $$ begin
 begin perform public.admin_delete_semester(pg_temp.setting('term'));
  raise exception 'Finalized semester deleted' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Only a semester without linked%' then raise; end if;
 end;
end $$;
select pg_temp.check_true((select semester_id=pg_temp.setting('term') from public.class_sessions where id=pg_temp.setting('combined')),'Historical classes are linked to their semester');
select set_config('attendx.test_colour_exam',public.admin_exam_period(jsonb_build_object(
 'title','ECE paper','starts_on',public.attendx_today()+3,'ends_on',public.attendx_today()+3))::text,true);
select public.admin_exam_paper(jsonb_build_object('period_id',pg_temp.setting('colour_exam'),'exam_date',public.attendx_today()+3,
 'subject_id',pg_temp.setting('subject'),'branch_id',pg_temp.setting('ece'),'lab_group_id',pg_temp.setting('lg1')));
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((public.student_semester_overview(public.attendx_today(),pg_temp.setting('term'))->'summary'->>'attended')::int=1,'Student can view their earlier semester separately');
select pg_temp.check_true(not exists(select 1 from public.exam_papers where period_id=pg_temp.setting('colour_exam')),'Another branch cannot read a targeted paper');
select pg_temp.check_true(exists(select 1 from public.semester_recaps where semester_id=pg_temp.setting('term')),'The student can see a fresh recap');
do $$ begin
 begin perform public.admin_cancel_with_credit(array[pg_temp.setting('cancelled')],'Unauthorized credit');
  raise exception 'Student granted bulk credits';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub',pg_temp.setting('cy')::text,true);
select pg_temp.check_true(exists(select 1 from public.exam_papers where period_id=pg_temp.setting('colour_exam')),'Only the matching branch and lab group can read the paper');
reset role;
update public.semesters set closed_at=now()-interval '168 hours' where id=pg_temp.setting('term');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true(not exists(select 1 from public.semester_recaps where semester_id=pg_temp.setting('term')),'Recap becomes unreadable exactly seven days after finalization');
select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select public.admin_cancel_with_credit(array[pg_temp.setting('cancelled')],'Approved campus activity');
select set_config('request.jwt.claim.sub',pg_temp.setting('alex')::text,true);
select pg_temp.check_true((select attendance_credited and counted and attendance_status='present' and not can_mark
 from public.attendance_history where session_id=pg_temp.setting('cancelled')),'Credited cancellations add a counted Present mark for the roster');
select pg_temp.check_true((public.student_summary(public.attendx_today(),public.attendx_today())->>'attended')::int=2,'Attendance totals include the credited cancelled class');

select set_config('request.jwt.claim.sub',pg_temp.setting('admin')::text,true);
select set_config('attendx.test_timed_exam',public.admin_publish_exam_plan(
 jsonb_build_object('title','Timed exams','starts_on',public.attendx_today()+5,'ends_on',public.attendx_today()+6),
 jsonb_build_object('exam_date',public.attendx_today()+6,'subject_id',pg_temp.setting('subject'),'starts_at','09:30','ends_at','11:00'))::text,true);
select pg_temp.check_true((select starts_at='09:30'::time and ends_at='11:00'::time from public.exam_papers where period_id=pg_temp.setting('timed_exam')),'Publishing a period can publish the first timed subject');
do $$ begin
 begin perform public.admin_exam_period(jsonb_build_object('id',pg_temp.setting('timed_exam'),'title','Timed exams',
  'starts_on',public.attendx_today()+5,'ends_on',public.attendx_today()+5));
  raise exception 'A saved subject exam was orphaned' using errcode='XX000';
 exception when raise_exception then
  if sqlerrm not like 'Keep the exam period wide enough%' then raise; end if;
 end;
end $$;
select pg_temp.check_true((public.admin_recovery_dashboard()->'blocked_resets' ? 'timetable'),'Recovery dashboard explains finalized timetable protection');

reset role;
insert into auth.mfa_factors(id,user_id,factor_type,status,secret,created_at,updated_at)
 values(gen_random_uuid(),pg_temp.setting('admin'),'totp','verified','test placeholder',now(),now());
set local role authenticated;
select set_config('request.jwt.claims','{}',true);
select pg_temp.check_true(not public.is_admin(),'Missing assurance does not grant admin access');
select set_config('request.jwt.claims','{"aal":"aal1"}',true);
select pg_temp.check_true(not public.is_admin(),'An enrolled administrator requires verification');
select pg_temp.check_true((select count(*)=1 from public.profiles),'Unverified administrator sees only their own profile');
select pg_temp.check_true(not exists(select 1 from public.admin_inbox_signal),'Unverified administrator cannot receive inbox signals');
do $$ begin
 begin perform public.admin_approval_queue(); raise exception 'Unverified administrator opened inbox'; exception when insufficient_privilege then null; end;
 begin perform public.admin_recovery_dashboard(); raise exception 'Unverified administrator accessed recovery'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claims','{"aal":"aal2"}',true);
select pg_temp.check_true(public.is_admin(),'Verified administrator can access privileged features');
select pg_temp.check_true(exists(select 1 from public.admin_inbox_signal),'Verified administrator can receive inbox signals');
select pg_temp.check_true((public.admin_approval_queue()->>'pending')::int=
 (select count(*) from public.registration_requests where status='pending'),'The inbox counts pending enrollment');
select pg_temp.check_true((public.admin_approval_queue()->>'corrections')::int=
 (select count(*) from public.attendance_correction_requests where status='pending'),'The inbox counts pending corrections');
select set_config('attendx.before_inbox_signal',(select changed_at::text from public.admin_inbox_signal),true);
reset role;
insert into public.student_support_requests(student_id,kind)
 values(pg_temp.setting('alex'),'password')
 on conflict(student_id,kind) where status='pending' do update set created_at=clock_timestamp();
set local role authenticated;
select pg_temp.check_true((select changed_at>current_setting('attendx.before_inbox_signal')::timestamptz
 from public.admin_inbox_signal),'A new support request updates the admin inbox signal');
select pg_temp.check_true((public.admin_approval_queue()->>'password')::int>=1,'Pending password requests reach the inbox');
select pg_temp.check_true((public.admin_approval_queue()->>'placement')::int=
 (select count(*) from public.student_support_requests where status='pending' and kind='placement'),'The inbox counts pending placement requests');
reset role;
set local role service_role;
with job as (select * from public.claim_push(10))
select pg_temp.check_true((select count(*)=1 from job where attempts=1 and tokens=array[repeat('a',40)]),'Only registered devices join the queue');
select pg_temp.check_true((select count(*)=0 from public.claim_push(10)),'A leased push job cannot be claimed twice');
reset role;
rollback;

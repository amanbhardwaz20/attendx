\set ON_ERROR_STOP on
begin;
create function pg_temp.check_true(assertion boolean, label text) returns void language plpgsql as $$
begin if assertion is distinct from true then raise exception '%',label; end if; end $$;
create function pg_temp.id(key text) returns uuid language sql stable as $$
 select current_setting('attendx.planning_'||key)::uuid
$$;
select set_config('attendx.planning_owner','10000000-0000-4000-8000-000000000001',true);
select set_config('attendx.planning_student','10000000-0000-4000-8000-000000000002',true);
select set_config('attendx.planning_ece',(select id::text from public.branches where name='ECE'),true);
select set_config('attendx.planning_it',(select id::text from public.branches where name='IT'),true);
select set_config('attendx.planning_lg5',(select id::text from public.lab_groups where name='LG5'),true);
select set_config('attendx.planning_lg6',(select id::text from public.lab_groups where name='LG6'),true);
select set_config(
 'attendx.planning_date',
 (
  select min(d)::text
  from generate_series(
   (now() at time zone 'Asia/Kolkata')::date + 3,
   (now() at time zone 'Asia/Kolkata')::date + 14,
   interval '1 day'
  ) g(d)
  where extract(isodow from d) <> 7
    and extract(isodow from d + interval '1 day') <> 7
    and not exists(select 1 from public.official_holidays h where h.active and h.holiday_date in (d::date, (d + interval '1 day')::date))
 ),
 true
);
insert into auth.users(id,email,raw_user_meta_data,email_confirmed_at) values
 (pg_temp.id('owner'),'owner@example.edu','{}',now());
insert into public.profiles(id,full_name,email,role,status) values
 (pg_temp.id('owner'),'Sangam','owner@example.edu','super_admin','approved');
insert into auth.users(id,email,raw_user_meta_data,raw_app_meta_data,email_confirmed_at) values
 (pg_temp.id('student'),'student-0000000000000000000000000000000a@id.attendx.invalid',
  jsonb_build_object('full_name','Planning Student','enrollment','20261504072','branch_id',pg_temp.id('ece'),'lab_group_id',pg_temp.id('lg5')),
  '{"attendx_student":true}',now());

set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.id('owner')::text,true);
select public.admin_decide(pg_temp.id('student'),'approved');
select public.admin_enrollment_rule('code',jsonb_build_object('prefix','2026150','digit_position',8,'digit','4','branch_id',pg_temp.id('ece')));
select public.admin_enrollment_rule('placement',jsonb_build_object('first_id','20261504001','last_id','20261504072','branch_id',pg_temp.id('ece'),'lab_group_id',pg_temp.id('lg5')));
select public.admin_enrollment_rule('placement',jsonb_build_object('first_id','20261504073','last_id','20261504104','branch_id',pg_temp.id('ece'),'lab_group_id',pg_temp.id('lg6')));
do $$ begin
 begin perform public.admin_enrollment_rule('placement',jsonb_build_object('first_id','20261504070','last_id','20261504074','branch_id',pg_temp.id('ece'),'lab_group_id',pg_temp.id('lg6')));raise exception 'Ambiguous ranges allowed';
 exception when raise_exception then if sqlerrm not like 'These enrollment ranges%' then raise; end if;end;
end $$;
select set_config('attendx.planning_exception',public.admin_enrollment_rule('placement',
 jsonb_build_object('first_id','20261504099','branch_id',pg_temp.id('it'),'lab_group_id',pg_temp.id('lg6')))::text,true);

reset role;
set local role anon;
select pg_temp.check_true((public.suggest_enrollment('20261504072')->>'lab_group')='LG5','Roll 72 stays in LG5');
select pg_temp.check_true((public.suggest_enrollment('20261504073')->>'lab_group')='LG6','Roll 73 starts LG6');
select pg_temp.check_true((public.suggest_enrollment('20261504104')->>'branch')='ECE','Range includes the last ID');
select pg_temp.check_true((public.suggest_enrollment('20261504099')->>'branch')='IT','Exact overrides numeric range');
select pg_temp.check_true((public.suggest_enrollment('20261504105')->>'branch')='ECE','Digit rule handles unmatched ranges');
select pg_temp.check_true(public.suggest_enrollment('20261504105')->>'lab_group' is null,'Digit rule does not infer an unconfigured group');
do $$ begin
 begin perform public.admin_enrollment_rule('placement','{}'); raise exception 'Unauthorized rule update'; exception when insufficient_privilege then null; end;
 begin perform public.request_student_password_reset('20261504072'); raise exception 'Anonymous SQL bypass'; exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role service_role;
select public.request_student_password_reset('20261504072');
select public.request_student_password_reset('20261504072');
select public.request_student_password_reset('20261504999');
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.id('owner')::text,true);
select pg_temp.check_true((public.admin_approval_queue()->>'support')::int=1,'Recovery alerts deduplicate');
select pg_temp.check_true((select count(*)=1 from public.notifications where category='student_support'),'Recovery alert appears in admin inbox');
select pg_temp.check_true(public.admin_begin_student_password_reset(pg_temp.id('student'))=pg_temp.id('student'),'Approved student can receive a reset');
select public.admin_complete_password_reset(pg_temp.id('student'));
select pg_temp.check_true((public.admin_approval_queue()->>'support')::int=0,'Completed recovery leaves the queue');

select set_config('attendx.planning_tutorial',
 public.admin_catalog('subjects',jsonb_build_object('name','Physics Tutorial','code','PT201','teaching_kind','tutorial'))::text,true);
select set_config('attendx.planning_lecture',public.admin_catalog('subjects',jsonb_build_object(
 'name','Physics','code','PT101','teaching_kind','lecture','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg5'),pg_temp.id('lg6')],'linked_subjects',array[pg_temp.id('tutorial')]))::text,true);
savepoint v21_links;
select public.admin_catalog('subjects',jsonb_build_object('name','Physics Lab','code','PL201','teaching_kind','lab','parent_lectures',array[pg_temp.id('lecture')]));
select pg_temp.check_true((select count(*)=2 from public.subject_links where lecture_id=pg_temp.id('lecture')),'Lecture can be chosen on the lab form');
rollback to v21_links;
select set_config('attendx.planning_slot',public.admin_weekly_slot(jsonb_build_object(
 'starts_on',current_setting('attendx.planning_date'),'subject_id',pg_temp.id('lecture'),'kind','lecture',
 'start_time','09:00','end_time','10:00','location','9001','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg5')]))::text,true);
select set_config('attendx.planning_other_slot',public.admin_weekly_slot(jsonb_build_object(
 'starts_on',current_setting('attendx.planning_date'),'subject_id',pg_temp.id('lecture'),'kind','lecture',
 'start_time','09:00','end_time','10:00','location','9101','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg6')]))::text,true);
select pg_temp.check_true((select count(*)=6 from public.class_sessions where weekly_slot_id=pg_temp.id('slot')),'Six weekly sessions materialized in the horizon');
select public.admin_refresh_weekly();
select pg_temp.check_true((select count(*)=6 from public.class_sessions where weekly_slot_id=pg_temp.id('slot')),'Calendar refresh is idempotent');
select pg_temp.check_true((select count(*)=0 from public.session_roster r join public.class_sessions c on c.id=r.session_id
 where c.weekly_slot_id=pg_temp.id('other_slot') and r.student_id=pg_temp.id('student')),'Same branch can have a different lab group timetable');

select public.admin_weekly_holidays(array[extract(isodow from current_setting('attendx.planning_date')::date)::int]);
select pg_temp.check_true((select bool_and(r.exclusion='holiday') from public.session_roster r join public.class_sessions c on c.id=r.session_id
 where c.weekly_slot_id=pg_temp.id('slot')),'All weekly classes on recurring holiday are excluded');
select public.admin_set_holiday_exception(current_setting('attendx.planning_date')::date,true);
select public.admin_refresh_weekly();
select pg_temp.check_true((select not active from public.college_events where weekly and event_date=current_setting('attendx.planning_date')::date),'A one-day holiday exception survives materialization');
select pg_temp.check_true((select bool_and(r.exclusion is null) from public.session_roster r join public.class_sessions c on c.id=r.session_id
 where c.weekly_slot_id=pg_temp.id('slot') and c.local_date=current_setting('attendx.planning_date')::date),'Class eligibility is restored on the working day');
select public.admin_set_holiday_exception(current_setting('attendx.planning_date')::date,false);
select pg_temp.check_true((select active from public.college_events where weekly and event_date=current_setting('attendx.planning_date')::date),'Weekly rule can be restored for that date');

select public.admin_weekly_holidays('{}');
select pg_temp.check_true((select bool_and(r.exclusion is null) from public.session_roster r join public.class_sessions c on c.id=r.session_id
 where c.weekly_slot_id=pg_temp.id('slot')),'Removing weekly holiday restores unopened classes');

select pg_temp.check_true(public.admin_copy_weekday(extract(isodow from current_setting('attendx.planning_date')::date)::int,
 current_setting('attendx.planning_date')::date+1)=2,'Copy creates both lab group schedule sections on another day');
select pg_temp.check_true(public.admin_copy_weekday(extract(isodow from current_setting('attendx.planning_date')::date)::int,
 current_setting('attendx.planning_date')::date+1)=0,'Copying the same date again avoids duplicates');

select set_config('attendx.planning_skip',(select c.id::text from public.class_sessions c where c.weekly_slot_id=pg_temp.id('slot') order by c.local_date desc limit 1),true);
select public.admin_remove_session(pg_temp.id('skip'));
select public.admin_refresh_weekly();
select pg_temp.check_true((select count(*)=5 from public.class_sessions where weekly_slot_id=pg_temp.id('slot')),'Deleting one occurrence prevents recreation');

select set_config('attendx.planning_moved',(select c.id::text from public.class_sessions c where c.weekly_slot_id=pg_temp.id('slot') order by c.local_date desc limit 1),true);
select set_config('attendx.planning_old_day',(select c.local_date::text from public.class_sessions c where c.id=pg_temp.id('moved')),true);
select public.admin_save_session((select w.payload from public.weekly_slots w where w.id=pg_temp.id('slot'))
 ||jsonb_build_object('id',pg_temp.id('moved'),'local_date',current_setting('attendx.planning_old_day')::date+1));
select public.admin_refresh_weekly();
select pg_temp.check_true((select count(*)=0 from public.class_sessions where weekly_slot_id=pg_temp.id('slot')
 and local_date=current_setting('attendx.planning_old_day')::date),'Moving one occurrence does not recreate the old date');

select set_config('attendx.planning_period',(select c.id::text from public.class_sessions c where c.weekly_slot_id=pg_temp.id('slot') order by c.local_date limit 1),true);
select set_config('attendx.planning_tut_period',public.admin_save_session(jsonb_build_object(
 'local_date',current_setting('attendx.planning_date'),'subject_id',pg_temp.id('tutorial'),'kind','tutorial',
 'start_time','11:00','end_time','12:00','location','8201','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg5')]))::text,true);
reset role;
-- Move fixture marking windows to the recent past so the admin can finalize them.
update public.class_sessions set local_date=attendx.college_day()-1,starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour',
 opens_at=now()-interval '3 hours',closes_at=now()-interval '1 hour' where id in (pg_temp.id('period'),pg_temp.id('tut_period'));
set local role authenticated;
select public.admin_finalize(pg_temp.id('period'));
select public.admin_finalize(pg_temp.id('tut_period'));
select public.admin_correct(pg_temp.id('period'),pg_temp.id('student'),'present','Test fixture reviewed');
select public.admin_weekly_slot(jsonb_build_object('id',pg_temp.id('slot'),'active',false));
select pg_temp.check_true((select count(*)=1 from public.class_sessions where weekly_slot_id=pg_temp.id('slot') and state='conducted'),'Pausing preserves concluded occurrences');
select pg_temp.check_true((select weekly_override from public.class_sessions where id=pg_temp.id('moved')),'Pausing preserves a manually moved occurrence');

select set_config('request.jwt.claim.sub',pg_temp.id('student')::text,true);
select pg_temp.check_true((public.student_summary()->'bundles'->0->>'total')::int=2,'Linked tutorial and lecture totals combine without duplicates');
select pg_temp.check_true((public.student_summary()->'bundles'->0->>'attended')::int=1,'Combined attendance counts actual present sessions');
select pg_temp.check_true(jsonb_array_length(public.student_summary()->'bundles'->0->'risk_parts')=1,'Individual risk is shown for a missed tutorial');
select public.student_request_placement(pg_temp.id('ece'),pg_temp.id('lg6'));
select pg_temp.check_true((select count(*)=1 from public.student_support_requests where status='pending' and kind='placement'),'Student can submit placement change');
select pg_temp.check_true((select lab_group_id=pg_temp.id('lg5') from public.profiles),'Placement does not change before review');

select set_config('request.jwt.claim.sub',pg_temp.id('owner')::text,true);
select public.admin_review_support((select id from public.student_support_requests where kind='placement'),true);
select pg_temp.check_true((select lab_group_id=pg_temp.id('lg6') from public.profiles where id=pg_temp.id('student')),'Approval updates placement');
select pg_temp.check_true((select lab_group_id=pg_temp.id('lg5') from public.session_roster where session_id=pg_temp.id('period')),'Placement history stays intact');
select pg_temp.check_true(public.admin_remove_scope('branches',pg_temp.id('ece'))='archived','Referenced branch is archived');
select set_config('attendx.planning_unused',public.admin_catalog('lab_groups','{"name":"Unused test group"}')::text,true);
select pg_temp.check_true(public.admin_remove_scope('lab_groups',pg_temp.id('unused'))='deleted','Unused lab group can be deleted');
reset role;
update auth.users set raw_app_meta_data=jsonb_build_object('attendx_temporary_password',true,'attendx_temporary_expires',extract(epoch from now()+interval '1 hour')::bigint)
 where id=pg_temp.id('student');
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.id('student')::text,true);
select pg_temp.check_true((public.current_student_password_target()->>'temporary')::boolean,'Temporary account can access only its password-change identity');
do $$ begin
 begin perform public.student_overview(current_date); raise exception 'Temporary account accessed dashboard'; exception when insufficient_privilege then null; end;
 begin perform public.mark_attendance(pg_temp.id('tut_period')); raise exception 'Temporary account marked attendance'; exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;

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
select set_config('attendx.planning_date',((now() at time zone 'Asia/Kolkata')::date+3)::text,true);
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

select set_config('attendx.planning_tutorial',
 public.admin_catalog('subjects',jsonb_build_object('name','Physics Tutorial','code','PT201','teaching_kind','tutorial'))::text,true);
select set_config('attendx.planning_lecture',public.admin_catalog('subjects',jsonb_build_object(
 'name','Physics','code','PT101','teaching_kind','lecture','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg5'),pg_temp.id('lg6')],'linked_subjects',array[pg_temp.id('tutorial')]))::text,true);
select set_config('attendx.planning_slot',public.admin_weekly_slot(jsonb_build_object(
 'starts_on',current_setting('attendx.planning_date'),'subject_id',pg_temp.id('lecture'),'kind','lecture',
 'start_time','09:00','end_time','10:00','location','9001','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg5')]))::text,true);
select set_config('attendx.planning_other_slot',public.admin_weekly_slot(jsonb_build_object(
 'starts_on',current_setting('attendx.planning_date'),'subject_id',pg_temp.id('lecture'),'kind','lecture',
 'start_time','09:00','end_time','10:00','location','9101','branches',array[pg_temp.id('ece')],
 'lab_groups',array[pg_temp.id('lg6')]))::text,true);
select set_config('attendx.planning_term',public.admin_save_semester(jsonb_build_object('title','Winter','starts_on',public.attendx_today(),'ends_on',public.attendx_today()+115,'subjects',array[pg_temp.id('lecture')]))::text,true);
do $$
declare
 t uuid:=pg_temp.id('term'); w public.weekly_slots; b date:=date_trunc('week',public.attendx_today())::date+21;
 old_ids uuid[]; untouched uuid[]; edit jsonb; newplan jsonb; r uuid;
begin
 select * into strict w from public.weekly_slots where id=pg_temp.id('slot');
 select array_agg(id order by id) into old_ids from public.class_sessions where weekly_slot_id=w.id and local_date<b;
 select array_agg(id order by id) into untouched from public.class_sessions where weekly_slot_id=pg_temp.id('other_slot');
 newplan:=w.payload||jsonb_build_object('starts_on',b,'location','Studio','start_time','12:00','end_time','13:00');
 edit:=jsonb_build_object('id',w.id,'updated_at',w.updated_at,'ends_on',w.ends_on,'next',newplan);
 begin perform public.admin_change_week(t,b+1,jsonb_build_array(edit)); raise exception 'accepted midweek';
 exception when raise_exception then if sqlerrm not like 'Choose a future Monday%' then raise; end if; end;
 begin perform public.admin_change_week(t,b,jsonb_build_array(edit,jsonb_build_object('next',newplan))); raise exception 'accepted overlap';
 exception when raise_exception then if sqlerrm not ilike '%overlap%' then raise; end if; end;
 perform pg_temp.check_true((select ends_on is null from public.weekly_slots where id=w.id),'Atomic rollback');
 r:=public.admin_change_week(t,b,jsonb_build_array(edit));
 perform pg_temp.check_true((select array_agg(id order by id)=old_ids from public.class_sessions where weekly_slot_id=w.id),'Earlier sessions unchanged');
 perform pg_temp.check_true((select array_agg(id order by id)=untouched from public.class_sessions where weekly_slot_id=pg_temp.id('other_slot')),'Other lab preserved');
 perform pg_temp.check_true(exists(select from public.class_sessions where location='Studio' and local_date=b),'First Monday generated');
 perform pg_temp.check_true((public.admin_week_change_status(t)->>'id')::uuid=r,'Undo available');
 begin perform public.admin_change_week(t,b,jsonb_build_array(edit)); raise exception 'stale publish';
 exception when raise_exception then if sqlerrm not like 'This plan changed%' then raise; end if; end;
 -- Schedule an independent class more than five weeks out via the regular editor.
 perform public.admin_weekly_slot(w.payload||jsonb_build_object('starts_on',b+63,'semester_id',t,'start_time','16:00','end_time','17:00'));
 perform pg_temp.check_true((public.admin_week_change_status(t)->>'id')::uuid=r,'Unrelated plan leaves undo intact');
 perform public.admin_undo_week(t,r);
 perform pg_temp.check_true(not exists(select from public.class_sessions where location='Studio'),'Undo removes replacements');
 perform pg_temp.check_true((select count(*)=6 from public.class_sessions where weekly_slot_id=w.id),'Undo restores occurrences');
 begin perform public.admin_undo_week(t,r); raise exception 'duplicate undo';
 exception when raise_exception then if sqlerrm not like 'Undo is unavailable%' then raise; end if; end;
 r:=public.admin_change_week(t,b+49,jsonb_build_array(jsonb_set(edit,'{next,starts_on}',to_jsonb(b+49))));
 perform pg_temp.check_true(exists(select from public.weekly_slots where starts_on=b+49 and semester_id=t),'Beyond five weeks');
 perform public.admin_undo_week(t,r);
 r:=public.admin_change_week(t,b,jsonb_build_array(jsonb_set(edit,'{next}','null')));
 perform pg_temp.check_true((select ends_on=b-1 from public.weekly_slots where id=w.id),'End only');
 perform public.admin_undo_week(t,r);
 -- A shared class must remain one plan. It can be added, then completely undone.
 r:=public.admin_change_week(t,b,jsonb_build_array(jsonb_build_object('next',newplan||jsonb_build_object(
 'lab_groups',array[pg_temp.id('lg5'),pg_temp.id('lg6')]))));
 perform pg_temp.check_true((select count(*)=2 from public.class_sessions c join public.session_lab_groups g on g.session_id=c.id
 where c.location='Studio' and local_date=b),'Shared class reaches both groups');
 perform public.admin_undo_week(t,r);
 begin perform public.admin_change_week(t,b-28,jsonb_build_array(edit)); raise exception 'past publish';
 exception when raise_exception then if sqlerrm not like 'Choose a future Monday%' then raise; end if; end;
 begin perform public.admin_change_week(t,b+140,jsonb_build_array(edit)); raise exception 'outside semester';
 exception when raise_exception then if sqlerrm not like 'Choose a future Monday%' then raise; end if; end;
 perform set_config('request.jwt.claim.sub',pg_temp.id('student')::text,true);
 begin perform public.admin_change_week(t,b,jsonb_build_array(edit)); raise exception 'student allowed'; exception when insufficient_privilege then null; end;
 begin perform public.admin_undo_week(t,r); raise exception 'student allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
update public.class_sessions set weekly_override=true where weekly_slot_id=pg_temp.id('slot') and local_date>public.attendx_today()+21;
set local role authenticated;
select set_config('request.jwt.claim.sub',pg_temp.id('owner')::text,true);
do $$
declare w public.weekly_slots;
begin
 select * into w from public.weekly_slots where id=pg_temp.id('slot');
 begin
  perform public.admin_change_week(pg_temp.id('term'),date_trunc('week',public.attendx_today())::date+14,
   jsonb_build_array(jsonb_build_object('id',w.id,'updated_at',w.updated_at,'next',null)));
  raise exception 'override lost';
 exception when raise_exception then if sqlerrm not like 'This plan has a dated exception%' then raise; end if; end;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.admin_week_change_status(null); raise exception 'anonymous access'; exception when insufficient_privilege then null; end;
end $$;
rollback;

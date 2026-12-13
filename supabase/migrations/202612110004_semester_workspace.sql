begin;

alter table public.class_sessions add column semester_id uuid references public.semesters;
alter table public.class_sessions add column attendance_credit_at timestamptz;
alter table public.weekly_slots add column semester_id uuid references public.semesters;
alter table public.exam_periods add column semester_id uuid references public.semesters;
create index sessions_by_semester on public.class_sessions(semester_id,local_date);
create index plans_by_semester on public.weekly_slots(semester_id,starts_on);
create index exams_by_semester on public.exam_periods(semester_id,starts_on);

alter table public.class_sessions disable trigger closed_semester_class;
update public.class_sessions c set semester_id=t.id from public.semesters t where c.local_date between t.starts_on and t.ends_on;
alter table public.class_sessions enable trigger closed_semester_class;
update public.weekly_slots w set semester_id=t.id from public.semesters t where w.starts_on between t.starts_on and t.ends_on;
update public.exam_periods e set semester_id=t.id from public.semesters t where e.starts_on>=t.starts_on and e.ends_on<=t.ends_on;

create function attendx.link_semester() returns trigger
language plpgsql security definer set search_path='' as $$
declare plan_day date; last_day date; resolved uuid; former date;
begin
 if tg_table_name='class_sessions' then
  plan_day:=new.local_date; last_day:=plan_day;
  if tg_op='UPDATE' then former:=old.local_date; end if;
 else
  plan_day:=new.starts_on; last_day:=plan_day;
  if tg_op='UPDATE' then former:=old.starts_on; end if;
  if tg_table_name='exam_periods' then last_day:=new.ends_on; end if;
 end if;
 select t.id into resolved from public.semesters t where plan_day>=t.starts_on and last_day<=t.ends_on;
 if new.semester_id is not null and new.semester_id is distinct from resolved
 and (tg_op='INSERT' or new.semester_id is distinct from old.semester_id or former is not distinct from plan_day)
 then raise exception 'Choose dates within the selected semester'; end if;
 new.semester_id:=resolved;
 return new;
end $$;
revoke all on function attendx.link_semester() from public,anon,authenticated;
create trigger link_class_semester before insert or update of local_date,semester_id on public.class_sessions
 for each row execute function attendx.link_semester();
create trigger link_weekly_semester before insert or update of starts_on,semester_id on public.weekly_slots
 for each row execute function attendx.link_semester();
create trigger link_exam_semester before insert or update of starts_on,ends_on,semester_id on public.exam_periods
 for each row execute function attendx.link_semester();

alter policy own_semester_recap on public.semester_recaps
 using (student_id=(select auth.uid()) and (select attendx.is_approved_student()) and exists(
  select 1 from public.semesters t where t.id=semester_id and t.closed_at is not null
   and t.closed_at+interval '168 hours'>statement_timestamp()
 ));

create function public.admin_delete_semester(semester_key uuid) returns void
language plpgsql security definer set search_path='' as $$
declare term public.semesters;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into term from public.semesters where id=semester_key for update;
 if not found then raise exception 'Semester not found'; end if;
 if term.closed_at is not null or exists(select 1 from public.class_sessions where semester_id=term.id)
  or exists(select 1 from public.weekly_slots where semester_id=term.id)
  or exists(select 1 from public.exam_periods where semester_id=term.id)
 then raise exception 'Only a semester without linked classes, weekly plans or exams can be deleted. Finalized history is kept'; end if;
 delete from public.semesters where id=term.id;
end $$;
create trigger audit_semester_delete after delete on public.semesters for each row execute function attendx.audit();

alter table public.exam_papers add column branch_id uuid references public.branches;
alter table public.exam_papers add column lab_group_id uuid references public.lab_groups;
alter table public.exam_papers drop constraint exam_papers_period_id_subject_id_exam_date_key;
alter table public.exam_papers add unique nulls not distinct(period_id,subject_id,exam_date,branch_id,lab_group_id);

create function attendx.exam_subject_visible(course uuid, target_branch uuid, target_group uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles p
 where p.id=auth.uid() and p.role='student' and p.status='approved'
 and (target_branch is null or target_branch=p.branch_id) and (target_group is null or target_group=p.lab_group_id)
 and (not exists(select 1 from public.subject_branches b where b.subject_id=course)
   or exists(select 1 from public.subject_branches b where b.subject_id=course and b.branch_id=p.branch_id))
 and (not exists(select 1 from public.subject_lab_groups g where g.subject_id=course)
   or exists(select 1 from public.subject_lab_groups g where g.subject_id=course and g.lab_group_id=p.lab_group_id)))
$$;
revoke all on function attendx.exam_subject_visible(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function attendx.exam_subject_visible(uuid,uuid,uuid) to authenticated;
alter policy exam_paper_read on public.exam_papers using (
 (select public.is_admin()) or ((select attendx.is_approved_student()) and attendx.exam_subject_visible(subject_id,branch_id,lab_group_id)
 and exists(select 1 from public.exam_periods e where e.id=period_id and e.active and exam_date between e.starts_on and e.ends_on))
);

create function public.admin_cancel_with_credit(session_keys uuid[], explanation text) returns int
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions; key uuid; credited int:=0;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if coalesce(cardinality(session_keys),0)=0 or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Select classes and enter a reason for the attendance credit'; end if;
 for key in select distinct k from unnest(session_keys) k loop
  select * into item from public.class_sessions where id=key for update;
  if not found or item.state<>'scheduled' or item.removed_at is not null
   or attendx.exam_attendance_paused(item.local_date,item.count_during_exam)
   or exists(select 1 from public.semesters t where t.id=item.semester_id and t.closed_at is not null)
  then raise exception 'Credits apply to scheduled classes that count for attendance in an open semester'; end if;
  if not exists(select 1 from public.session_roster r where r.session_id=key and r.exclusion is null)
  then raise exception 'A selected class has no eligible students to credit'; end if;
  insert into public.attendance(session_id,student_id,status,recorded_by,correction_reason)
  select key,r.student_id,'present',auth.uid(),left('Cancellation credit · '||trim(explanation),500)
   from public.session_roster r where r.session_id=key and r.exclusion is null
  on conflict(session_id,student_id) do update set status='present',recorded_by=excluded.recorded_by,
   correction_reason=excluded.correction_reason,updated_at=now();
  update public.class_sessions set state='conducted',attendance_credit_at=now(),cancellation_reason=trim(explanation) where id=key;
  credited:=credited+1;
 end loop;
 return credited;
end $$;

revoke all on function public.admin_delete_semester(uuid),public.admin_cancel_with_credit(uuid[],text) from public,anon,authenticated;
grant execute on function public.admin_delete_semester(uuid),public.admin_cancel_with_credit(uuid[],text) to authenticated;

create or replace function public.admin_save_semester(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare key uuid:=coalesce((data->>'id')::uuid,gen_random_uuid()); previous public.semesters;
 first_day date:=(data->>'starts_on')::date; last_day date:=(data->>'ends_on')::date;
 selected uuid[]:=attendx.strings(data,'subjects'); plan uuid;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into previous from public.semesters where id=key for update;
 if previous.closed_at is not null then raise exception 'This semester is already finalized'; end if;
 if first_day is null or last_day is null or last_day<first_day or last_day-first_day>366
  or coalesce(length(trim(data->>'title')),0) not between 1 and 120
 then raise exception 'Enter a semester title and valid first and last dates'; end if;
 if previous.id is not null and (first_day<>previous.starts_on or last_day<>previous.ends_on) and (
  exists(select 1 from public.class_sessions c where c.semester_id=key and c.local_date not between first_day and last_day)
  or exists(select 1 from public.weekly_slots w where w.semester_id=key and w.starts_on not between first_day and last_day)
  or exists(select 1 from public.exam_periods e where e.semester_id=key and (e.starts_on<first_day or e.ends_on>last_day))
 ) then raise exception 'Keep linked classes, weekly plans and exams inside the semester dates'; end if;
 if exists(select 1 from public.semesters s where s.id<>key and daterange(s.starts_on,s.ends_on,'[]') && daterange(first_day,last_day,'[]'))
 then raise exception 'Semester dates overlap another semester'; end if;
 if previous.id is not null and last_day<previous.ends_on and exists(
  select 1 from public.class_sessions c where c.local_date between first_day and previous.ends_on and c.local_date>last_day
  and (c.state='conducted' or exists(select 1 from public.attendance a where a.session_id=c.id)))
 then raise exception 'The last date must include all classes with attendance already recorded'; end if;
 insert into public.semesters(id,title,starts_on,ends_on) values(key,trim(data->>'title'),first_day,last_day)
 on conflict(id) do update set title=excluded.title,starts_on=excluded.starts_on,ends_on=excluded.ends_on;
 update public.class_sessions set semester_id=key where semester_id is null and local_date between first_day and last_day;
 update public.weekly_slots set semester_id=key where semester_id is null and starts_on between first_day and last_day;
 update public.exam_periods set semester_id=key where semester_id is null and starts_on>=first_day and ends_on<=last_day;
 if data ? 'subjects' then
  delete from public.semester_subjects where semester_id=key;
  insert into public.semester_subjects(semester_id,subject_id) select key,unnest(selected);
 end if;
 -- Stop earlier repeating plans at the boundary; a new term starts with its own plans.
 for plan in update public.weekly_slots set ends_on=first_day-1
  where starts_on<first_day and (ends_on is null or ends_on>=first_day) returning id
 loop perform attendx.trim_weekly(plan,first_day-1); end loop;
 if previous.id is not null and last_day<previous.ends_on then
  for plan in update public.weekly_slots set active=false
   where starts_on>last_day and starts_on<=previous.ends_on and active returning id
  loop perform attendx.trim_weekly(plan,last_day); end loop;
 end if;
 for plan in select id from public.weekly_slots where starts_on between first_day and last_day
 loop perform attendx.trim_weekly(plan,last_day); end loop;
 return key;
end $$;


create or replace function attendx.save_class(data jsonb, alert_students boolean) returns uuid
language plpgsql security definer set search_path='' as $$
declare session_key uuid := coalesce((data->>'id')::uuid,gen_random_uuid()); subject_key uuid := (data->>'subject_id')::uuid;
 component_key uuid := (data->>'component_id')::uuid; session_type public.session_kind := (data->>'kind')::public.session_kind;
 branches uuid[] := attendx.strings(data,'branches'); groups uuid[] := attendx.strings(data,'lab_groups');
 start_time timestamptz; end_time timestamptz; day date := (data->>'local_date')::date;
 cfg public.app_settings; existing public.class_sessions; overrides boolean;
 prior_audience uuid[]; opening timestamptz;
begin
 perform attendx.schedule_lock();
 select * into cfg from public.app_settings;
 start_time := (day + (data->>'start_time')::time) at time zone cfg.timezone;
 end_time := (day + (data->>'end_time')::time) at time zone cfg.timezone;
 opening := start_time - make_interval(mins=>cfg.mark_before);
 if day is null or opening<=now() or end_time<=start_time then raise exception 'Schedule a future session with an end time after its start'; end if;
 if data->>'semester_id' is not null and not exists(select 1 from public.semesters t
  where t.id=(data->>'semester_id')::uuid and day between t.starts_on and t.ends_on and t.closed_at is null)
 then raise exception 'The class date must be inside the selected semester'; end if;
 if exists(select 1 from public.semesters t where day between t.starts_on and t.ends_on and
   (t.closed_at is not null or (exists(select 1 from public.semester_subjects ss where ss.semester_id=t.id)
    and not exists(select 1 from public.semester_subjects ss where ss.semester_id=t.id and ss.subject_id=subject_key))))
 then raise exception 'Choose a subject in the open semester for this date'; end if;
 if cardinality(branches)=0 or not attendx.scope_valid(branches,groups) then raise exception 'Select active participating branches and groups'; end if;
 if not exists(select 1 from public.subjects where id=subject_key and active and is_lab=(session_type='lab') and (teaching_kind<>'tutorial' or session_type='tutorial')) then raise exception 'Select an active subject of the correct type'; end if;
 if exists(select 1 from public.subject_branches where subject_id=subject_key)
 and exists(select 1 from unnest(branches) b(id) where not exists(select 1 from public.subject_branches where subject_id=subject_key and branch_id=b.id))
 then raise exception 'Subject is unavailable for one of the selected branches'; end if;
 if exists(select 1 from public.subject_lab_groups where subject_id=subject_key) then
  if cardinality(groups)=0 then select array_agg(lab_group_id) into groups from public.subject_lab_groups where subject_id=subject_key; end if;
  if not attendx.scope_valid(branches,groups) or exists(select 1 from unnest(groups) g(id) where not exists(
    select 1 from public.subject_lab_groups where subject_id=subject_key and lab_group_id=g.id))
  then raise exception 'Subject is unavailable for one of the selected lab groups'; end if;
 end if;
 if session_type='lab' and (cardinality(groups)=0 or not exists(select 1 from public.lab_components where id=component_key and subject_id=subject_key and active))
 then raise exception 'Lab sessions require an active component and lab groups'; end if;
 if session_type<>'lab' and component_key is not null then raise exception 'Components are only available for labs'; end if;
 select * into existing from public.class_sessions where id=session_key for update;
 if found and (existing.state<>'scheduled' or existing.opens_at<=now() or exists(select 1 from public.attendance where session_id=session_key)
 or exists(select 1 from public.session_cancellation_branches where session_id=session_key)
 or exists(select 1 from public.session_cancellation_groups where session_id=session_key))
 then raise exception 'Sessions with an open marking window or attendance history cannot be edited'; end if;
 overrides := attendx.overlaps(session_key,start_time,end_time,branches,groups);
 if attendx.exam_attendance_paused(day,false) and coalesce((data->>'count_during_exam')::boolean,false) then
  select exists(select 1 from public.class_sessions c where c.id<>session_key and c.state='scheduled'
   and c.count_during_exam is true and tstzrange(c.starts_at,c.ends_at,'[)') && tstzrange(start_time,end_time,'[)')
   and exists(select 1 from public.session_branches b where b.session_id=c.id and b.branch_id=any(branches))
   and (cardinality(groups)=0 or not exists(select 1 from public.session_lab_groups g where g.session_id=c.id)
    or exists(select 1 from public.session_lab_groups g where g.session_id=c.id and g.lab_group_id=any(groups)))) into overrides;
 end if;
 if overrides and coalesce(length(trim(data->>'overlap_reason')),0)<5 then raise exception 'Timetable overlap. Supply an authorization reason to override'; end if;
 select coalesce(array_agg(student_id),'{}') into prior_audience from public.session_roster where session_id=session_key;
 insert into public.class_sessions(id,subject_id,component_id,kind,local_date,starts_at,ends_at,opens_at,closes_at,location,teacher,count_during_exam)
 values(session_key,subject_key,component_key,session_type,day,start_time,end_time,opening,end_time+make_interval(mins=>cfg.mark_after),
 trim(data->>'location'),coalesce(trim(data->>'teacher'),''),
 case when (data->>'count_during_exam')::boolean then true end)
 on conflict(id) do update set subject_id=excluded.subject_id,component_id=excluded.component_id,kind=excluded.kind,
 local_date=excluded.local_date,starts_at=excluded.starts_at,ends_at=excluded.ends_at,opens_at=excluded.opens_at,
 closes_at=excluded.closes_at,location=excluded.location,teacher=excluded.teacher,
 count_during_exam=case when data ? 'count_during_exam' then excluded.count_during_exam else public.class_sessions.count_during_exam end;
 delete from public.session_roster where session_id=session_key;
 delete from public.session_branches where session_id=session_key;
 delete from public.session_lab_groups where session_id=session_key;
 insert into public.session_branches select session_key,unnest(branches);
 insert into public.session_lab_groups select session_key,unnest(groups);
 insert into public.session_roster(session_id,student_id,branch_id,lab_group_id,exclusion)
 select session_key,p.id,p.branch_id,p.lab_group_id,
  attendx.exclusion_for(session_key,day,p.branch_id,p.lab_group_id)
 from public.profiles p join auth.users u on u.id=p.id
 where p.role='student' and p.status='approved' and u.email_confirmed_at is not null and p.branch_id=any(branches)
 and (cardinality(groups)=0 or p.lab_group_id=any(groups));
 if overrides then
  insert into public.admin_audit_logs(actor,action,entity,record_key,after_data)
  values(auth.uid(),'override_overlap','class_sessions',session_key::text,jsonb_build_object('reason',data->>'overlap_reason'));
 end if;
 if alert_students then
 insert into public.notifications(student_id,category,title,body)
 select id,'timetable',case when existing.id is null then 'New class scheduled' else 'Class timetable changed' end,
 (select name from public.subjects where id=subject_key)||' · '||day::text
 from (select student_id as id from public.session_roster where session_id=session_key union select unnest(prior_audience)) audience;
 end if;
 return session_key;
end $$;




create or replace function public.admin_weekly_slot(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare slot_key uuid:=coalesce(nullif(data->>'id','')::uuid,gen_random_uuid());
 first_day date:=nullif(data->>'starts_on','')::date; item uuid;
 payload jsonb:=data-'id'-'starts_on'-'active'-'local_date'-'semester_id'; enabled boolean:=coalesce((data->>'active')::boolean,true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if enabled and (first_day is null or first_day>attendx.college_day()+35 or payload->>'subject_id' is null)
  then raise exception 'Choose a subject and a first date in the next five weeks'; end if;
 if enabled and data->>'semester_id' is not null and not exists(select 1 from public.semesters t
  where t.id=(data->>'semester_id')::uuid and first_day between t.starts_on and t.ends_on and t.closed_at is null)
 then raise exception 'The first class must start within the selected semester'; end if;
 if enabled and exists(select 1 from public.semesters where first_day between starts_on and ends_on and closed_at is not null)
 then raise exception 'This semester is already finalized'; end if;
 if not enabled then
  update public.weekly_slots set active=false,last_error=null,updated_at=now() where id=slot_key;
  if not found then raise exception 'Weekly timetable slot not found'; end if;
 else
  insert into public.weekly_slots(id,starts_on,payload) values(slot_key,first_day,payload)
  on conflict(id) do update set starts_on=excluded.starts_on,payload=excluded.payload,active=true,last_error=null,updated_at=now();
 end if;
 for item in select c.id from public.class_sessions c
 where c.weekly_slot_id=slot_key and not c.weekly_override and c.state='scheduled' and c.opens_at>now()
 and not exists(select 1 from public.attendance where session_id=c.id)
 and not exists(select 1 from public.session_cancellation_branches where session_id=c.id)
 and not exists(select 1 from public.session_cancellation_groups where session_id=c.id)
 loop
  perform attendx.remove_future_class(item,false);
 end loop;
 if enabled then
  perform attendx.materialize_holidays();
  perform attendx.fill_weekly_slot(slot_key);
 end if;
 return slot_key;
end $$;


create or replace function public.admin_exam_period(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare period_id uuid:=coalesce((data->>'id')::uuid,gen_random_uuid()); existing public.exam_periods;
 first_day date:=(data->>'starts_on')::date; last_day date:=(data->>'ends_on')::date;
 caption text:=trim(data->>'title'); notes text:=coalesce(trim(data->>'details'),'');
 enabled boolean:=coalesce((data->>'active')::boolean,true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into existing from public.exam_periods where id=period_id for update;
 if existing.id is not null and existing.ends_on<attendx.college_day()
 then raise exception 'Past exam periods cannot be changed'; end if;
 if existing.id is not null and existing.starts_on<attendx.college_day()
  and (first_day is distinct from existing.starts_on or enabled is distinct from existing.active)
 then raise exception 'For an exam period underway, keep the start date and status and adjust its end date'; end if;
 if first_day is null or last_day is null or last_day<attendx.college_day()
  or (first_day<attendx.college_day() and existing.id is null)
  or (first_day<attendx.college_day() and first_day is distinct from existing.starts_on)
  or last_day<first_day
  or last_day-first_day>90 or coalesce(length(caption),0) not between 1 and 120 or length(notes)>2000
 then raise exception 'Choose today or a future date range and enter an exam title'; end if;
 if data->>'semester_id' is not null and not exists(select 1 from public.semesters t
  where t.id=(data->>'semester_id')::uuid and first_day>=t.starts_on and last_day<=t.ends_on and t.closed_at is null)
 then raise exception 'Keep exam dates within the selected semester'; end if;
 if enabled and exists(
  select 1 from public.exam_periods e where e.active and e.id<>period_id
   and daterange(e.starts_on,e.ends_on,'[]') && daterange(first_day,last_day,'[]')
 ) then raise exception 'This overlaps another exam period. Edit that period or choose different dates'; end if;
 insert into public.exam_periods(id,title,starts_on,ends_on,details,active) values(period_id,caption,first_day,last_day,notes,enabled)
 on conflict(id) do update set title=excluded.title,starts_on=excluded.starts_on,ends_on=excluded.ends_on,
  details=excluded.details,active=excluded.active,updated_at=now();
 return period_id;
end $$;


create or replace function public.admin_exam_paper(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare paper public.exam_papers; period public.exam_periods;
 course uuid:=(data->>'subject_id')::uuid; branch_key uuid:=(data->>'branch_id')::uuid;
 group_key uuid:=(data->>'lab_group_id')::uuid;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if data ? 'id' then
  delete from public.exam_papers where id=(data->>'id')::uuid and exam_date>=attendx.college_day() returning * into paper;
  if not found then raise exception 'Choose a current or future exam paper to remove'; end if;
  return paper.id;
 end if;
 select * into period from public.exam_periods where id=(data->>'period_id')::uuid and active;
 if not found or (data->>'exam_date')::date is null
  or (data->>'exam_date')::date not between greatest(period.starts_on,attendx.college_day()) and period.ends_on
 then raise exception 'Choose a current or future date in this exam period'; end if;
 if not exists(select 1 from public.subjects where id=course and active)
 or (branch_key is not null and not exists(select 1 from public.branches where id=branch_key and active))
 or (group_key is not null and not exists(select 1 from public.lab_groups where id=group_key and active))
 then raise exception 'Choose an active subject, branch and lab group'; end if;
 if (branch_key is not null and exists(select 1 from public.subject_branches where subject_id=course)
  and not exists(select 1 from public.subject_branches where subject_id=course and branch_id=branch_key))
 or (group_key is not null and exists(select 1 from public.subject_lab_groups where subject_id=course)
  and not exists(select 1 from public.subject_lab_groups where subject_id=course and lab_group_id=group_key))
 then raise exception 'The subject is unavailable for that branch or lab group'; end if;
 if period.semester_id is not null and exists(select 1 from public.semester_subjects where semester_id=period.semester_id)
 and not exists(select 1 from public.semester_subjects where semester_id=period.semester_id and subject_id=course)
 then raise exception 'Choose a subject assigned to this semester'; end if;
 insert into public.exam_papers(period_id,exam_date,subject_id,branch_id,lab_group_id)
 values(period.id,(data->>'exam_date')::date,course,branch_key,group_key) returning * into paper;
 return paper.id;
end $$;


create or replace view public.attendance_history with (security_invoker=true) as
 select r.session_id,r.student_id,r.branch_id,r.lab_group_id,s.subject_id,s.component_id,s.kind,s.local_date,
 s.starts_at,s.ends_at,s.opens_at,s.closes_at,s.location,s.teacher,s.state,
 attendx.projected_status(s.state,r.exclusion,case when not exam.paused then a.status end) as attendance_status,
 s.state<>'cancelled' and r.exclusion is null and a.status is not null and not exam.paused
 and (s.state='conducted' or s.ends_at<=now())
 and (s.attendance_credit_at is null or s.local_date<=public.attendx_today()) as counted,
 a.recorded_at,sub.name as subject_name,sub.code as subject_code,comp.name as component_name,
 (select string_agg(b.name,' + ' order by b.name) from public.session_branches sb join public.branches b on b.id=sb.branch_id where sb.session_id=s.id) branches,
 (select string_agg(g.name,', ' order by g.name) from public.session_lab_groups sg join public.lab_groups g on g.id=sg.lab_group_id where sg.session_id=s.id) lab_groups,
 s.local_date=public.attendx_today() and s.state='scheduled' and r.exclusion is null and not exam.paused as can_mark,
 exam.paused and s.state<>'cancelled' and r.exclusion is null as exam_excluded,
 s.attendance_credit_at is not null as attendance_credited,s.semester_id
 from public.session_roster r join public.class_sessions s on s.id=r.session_id join public.subjects sub on sub.id=s.subject_id
 left join public.lab_components comp on comp.id=s.component_id left join public.attendance a using(session_id,student_id)
 cross join lateral (select attendx.exam_attendance_paused(s.local_date,s.count_during_exam) as paused) exam
 where s.removed_at is null;


create or replace function public.student_set_attendance(session_key uuid, new_status public.attendance_state)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare student_key uuid:=auth.uid(); item public.class_sessions; stamp timestamptz;
begin
 perform pg_advisory_xact_lock_shared(874623,1);
 if not attendx.is_approved_student() then
  raise exception 'An approved student account is required' using errcode='42501';
 end if;
 if new_status is null or new_status not in ('present','absent') then raise exception 'Choose Present or Absent'; end if;
 select * into item from public.class_sessions where id=session_key for share;
 if not found or item.state='cancelled' or not exists(
  select 1 from public.session_roster where session_id=session_key and student_id=student_key and exclusion is null
 ) then raise exception 'You are not eligible for this session' using errcode='42501'; end if;
 if item.attendance_credit_at is not null then raise exception 'Attendance was already credited by the college'; end if;
 if attendx.exam_attendance_paused(item.local_date,item.count_during_exam)
 then raise exception 'Attendance is paused for this class during exams'; end if;
 if item.local_date<>(clock_timestamp() at time zone (select timezone from public.app_settings))::date then
  raise exception 'You can change attendance on the class date. Request a correction for a past date.';
 end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 values(session_key,student_key,new_status,student_key)
 on conflict(session_id,student_id) do update set status=excluded.status,recorded_by=excluded.recorded_by,
  correction_reason=null,updated_at=now()
 where public.attendance.status is distinct from excluded.status
 returning recorded_at into stamp;
 if stamp is null then
  select a.recorded_at into stamp from public.attendance a where a.session_id=session_key and a.student_id=student_key;
 end if;
 return stamp;
end $$;



create or replace function public.admin_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg public.app_settings; day date; result jsonb;
begin
 perform attendx.require_admin(); select * into cfg from public.app_settings; day:=(now() at time zone cfg.timezone)::date;
 with totals as (
  select r.student_id,count(*) total,count(*) filter(where a.status='present') attended
  from public.session_roster r join public.class_sessions s on s.id=r.session_id
  left join public.attendance a using(session_id,student_id)
  where r.exclusion is null and a.status is not null and s.state<>'cancelled' and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam)
  and (s.state='conducted' or s.ends_at<=now()) and (s.attendance_credit_at is null or s.local_date<=attendx.college_day()) group by r.student_id
 )
 select jsonb_build_object('students',(select count(*) from public.profiles where role='student' ),
 'branches',(select count(*) from public.branches where active),'groups',(select count(*) from public.lab_groups where active),
 'sessions',(select count(*) from public.class_sessions where local_date=day and state='scheduled' and not attendx.exam_attendance_paused(local_date,count_during_exam)),
 'pending',(select count(*) from public.registration_requests where status='pending'),
 'below',(select count(*) from totals where attended*10000<total*cfg.threshold_bps),
 'total',coalesce((select sum(total) from totals),0),'attended',coalesce((select sum(attended) from totals),0),
 'audit',coalesce((select jsonb_agg(to_jsonb(l)) from (select * from public.admin_audit_logs order by id desc limit 6) l),'[]')) into result;
 return result;
end $$;


create or replace function public.admin_report(dimension text, from_day date, to_day date, below_only boolean default false)
returns table(label text,total bigint,attended bigint,missed bigint,percentage numeric)
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 if dimension is null or dimension not in ('branch','lab_group','subject','student','combined','week') or from_day is null or to_day is null or to_day<from_day
 then raise exception 'Choose a report type and valid date range'; end if;
 return query
 with rows as (
 select case dimension when 'branch' then b.name when 'lab_group' then g.name when 'subject' then sub.code||' · '||sub.name
 when 'student' then p.enrollment||' · '||p.full_name when 'week' then date_trunc('week',s.local_date::timestamp)::date::text
 else s.local_date::text||' · '||sub.name||' · '||scope.branches||' · '||left(s.id::text,8) end as bucket,a.status
 from public.session_roster r join public.class_sessions s on s.id=r.session_id
 join public.branches b on b.id=r.branch_id join public.lab_groups g on g.id=r.lab_group_id
 join public.subjects sub on sub.id=s.subject_id join public.profiles p on p.id=r.student_id
 left join public.attendance a using(session_id,student_id)
 left join lateral (select count(*) participants,string_agg(b2.name,' + ' order by b2.name) branches
  from public.session_branches sb join public.branches b2 on b2.id=sb.branch_id where sb.session_id=s.id and dimension='combined') scope on true
 where s.state<>'cancelled' and r.exclusion is null and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam) and a.status is not null
 and (s.state='conducted' or s.ends_at<=now()) and (s.attendance_credit_at is null or s.local_date<=attendx.college_day()) and s.local_date between from_day and to_day
 and (dimension<>'combined' or scope.participants>1)
 ), grouped as (select bucket,count(*) n,count(*) filter(where status='present') y,count(*) filter(where status='absent') m from rows group by bucket)
 select bucket,n,y,m,round(100.0*y/n,2) from grouped
 where not below_only or y*10000<n*(select threshold_bps from public.app_settings)
 order by bucket;
end $$;



create function public.student_semester_overview(today date, selected_semester uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare term public.semesters;
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if selected_semester is null then return public.student_overview(today); end if;
 select * into term from public.semesters where id=selected_semester and starts_on<=attendx.college_day();
 if not found then raise exception 'Choose an available semester'; end if;
 return jsonb_build_object(
 'summary', public.student_summary(term.starts_on,term.ends_on),
 'history', coalesce((select jsonb_agg(to_jsonb(h) order by h.starts_at,h.session_id) from public.student_history(greatest(today,term.starts_on),least(today+30,term.ends_on)) h),'[]'::jsonb),
 'recent', coalesce((select jsonb_agg(to_jsonb(h) order by h.starts_at,h.session_id) from public.student_history(greatest(least(today,term.ends_on)-21,term.starts_on),least(today,term.ends_on)) h),'[]'::jsonb),
 'events', coalesce((select jsonb_agg(to_jsonb(e) order by e.event_date) from (
  select e.* from public.college_events e where e.event_date>=today and attendx.has_event(e.id)
  order by e.event_date limit 10
 ) e),'[]'::jsonb),
 'announcements', coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
  select a.* from public.announcements a where attendx.has_announcement(a.id) order by a.created_at desc limit 3
 ) a),'[]'::jsonb),
 'notifications', coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at desc) from (
  select n.* from public.notifications n where n.student_id=auth.uid() and n.category in ('announcement','notice') order by n.created_at desc limit 3
 ) n),'[]'::jsonb),
 'unread', (select count(*) from public.notifications n where n.student_id=auth.uid() and n.category in ('announcement','notice') and n.read_at is null)
 );
end $$;


revoke all on function public.student_semester_overview(date,uuid) from public,anon,authenticated;
grant execute on function public.student_semester_overview(date,uuid) to authenticated;
notify pgrst, 'reload schema';
commit;

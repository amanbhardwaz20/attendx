-- AttendX V21. Apply after V20. Existing records are retained.
begin;
do $$ begin
 if to_regprocedure('public.admin_change_week(uuid,date,jsonb)') is null then
 raise exception 'Install the V20 database upgrade first'; end if;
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
 s.local_date=public.attendx_today() and s.state='scheduled' and r.exclusion is null and not exam.paused and a.correction_reason is null as can_mark,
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
 if exists(select 1 from public.attendance a where a.session_id=session_key and a.student_id=student_key and a.correction_reason is not null)
 then raise exception 'This mark was corrected by the college. Contact student support.'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 values(session_key,student_key,new_status,student_key)
 on conflict(session_id,student_id) do update set status=excluded.status,recorded_by=excluded.recorded_by,
  correction_reason=null,updated_at=now()
 where public.attendance.correction_reason is null and public.attendance.status is distinct from excluded.status
 returning recorded_at into stamp;
 if stamp is null then
  if exists(select 1 from public.attendance a where a.session_id=session_key and a.student_id=student_key and a.correction_reason is not null)
  then raise exception 'Your administrator changed this mark. Refresh the timetable.'; end if;
  select a.recorded_at into stamp from public.attendance a where a.session_id=session_key and a.student_id=student_key;
 end if;
 return stamp;
end $$;

create or replace function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
declare recorded public.attendance_state;
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Choose an attendance status and enter a reason of 3 to 500 characters'; end if;
 perform pg_advisory_xact_lock_shared(874623,1);
 if exists(select 1 from public.class_sessions c join public.semesters t
  on c.local_date between t.starts_on and t.ends_on where c.id=session_key and t.closed_at is not null)
 then raise exception 'This semester is finalized and its attendance is locked'; end if;
 select coalesce(a.status,'pending'::public.attendance_state) into recorded
 from public.session_roster r join public.class_sessions s on s.id=r.session_id
 left join public.attendance a on a.session_id=r.session_id and a.student_id=r.student_id
 where r.session_id=session_key and r.student_id=auth.uid() and r.exclusion is null
 and s.removed_at is null and s.attendance_credit_at is null and s.state<>'cancelled' and s.local_date<attendx.college_day()
 and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam);
 if not found then raise exception 'Corrections can be requested for eligible past sessions only'; end if;
 if recorded=new_status then raise exception 'Attendance is already marked %. Refresh the timetable.', recorded; end if;
 insert into public.attendance_correction_requests(session_id,student_id,desired_status,reason,recorded_status)
 values(session_key,auth.uid(),new_status,trim(explanation),recorded)
 on conflict(session_id,student_id) where status='pending' do update
 set desired_status=excluded.desired_status,reason=excluded.reason,recorded_status=excluded.recorded_status,
     created_at=now();
end $$;

create or replace function public.admin_review_attendance(request_key uuid, accepted boolean)
returns void language plpgsql security definer set search_path='' as $$
declare item public.attendance_correction_requests;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.attendance_correction_requests where id=request_key and status='pending' for update;
 if not found or accepted is null then raise exception 'Choose a pending attendance application'; end if;
 if accepted and exists(select 1 from public.class_sessions where id=item.session_id and (removed_at is not null or attendance_credit_at is not null))
 then raise exception 'This class was removed or credited. Decline the old request.'; end if;
 if accepted and not exists(select 1 from public.attendance a
  where a.session_id=item.session_id and a.student_id=item.student_id and a.status=item.desired_status) then
  perform public.admin_correct(item.session_id,item.student_id,item.desired_status,left('Student request · '||item.reason,500));
 end if;
 update public.attendance_correction_requests set status=case when accepted then 'resolved' else 'declined' end,
  reviewed_at=now() where id=request_key;
end $$;

create or replace function public.admin_catalog(resource text, data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare item uuid := coalesce((data->>'id')::uuid,gen_random_uuid()); label text := trim(data->>'name');
 enabled boolean := coalesce((data->>'active')::boolean,true); branches uuid[]; groups uuid[]; links uuid[]; teaching public.session_kind; old_subject uuid;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 case resource
 when 'branches' then
  insert into public.branches(id,name,active) values(item,label,enabled)
  on conflict(id) do update set name=excluded.name,active=excluded.active;
 when 'lab_groups' then
  insert into public.lab_groups(id,name,active) values(item,label,enabled)
  on conflict(id) do update set name=excluded.name,active=excluded.active;
 when 'subjects' then
  branches := attendx.strings(data,'branches');
  groups := attendx.strings(data,'lab_groups');
  links := attendx.strings(data,'linked_subjects');
  teaching:=coalesce((data->>'teaching_kind')::public.session_kind,
    case when (data->>'is_lab')::boolean then 'lab'::public.session_kind else 'lecture'::public.session_kind end);
  if not attendx.scope_valid(branches,groups) then raise exception 'Use active branches and lab groups'; end if;
  if exists(select 1 from public.class_sessions where subject_id=item and
    ((kind='lab')<>(teaching='lab') or (teaching='tutorial' and kind<>'tutorial')))
  then raise exception 'A scheduled subject cannot change to an incompatible type'; end if;
  if teaching='lecture' and exists(select 1 from unnest(links) x(id) where x.id=item or not exists(
    select 1 from public.subjects s where s.id=x.id and s.active and s.teaching_kind in ('lab','tutorial')))
  then raise exception 'Link only active tutorial and lab subjects'; end if;
  if teaching='lecture' and exists(select 1 from public.subject_links where part_id=item)
  then raise exception 'Remove this subject from its lecture bundle before changing its type'; end if;
  insert into public.subjects(id,name,code,active,is_lab,policy,teaching_kind)
  values(item,label,upper(trim(data->>'code')),enabled,teaching='lab',coalesce((data->>'policy')::public.lab_policy,'by_session'),teaching)
  on conflict(id) do update set name=excluded.name,code=excluded.code,active=excluded.active,is_lab=excluded.is_lab,policy=excluded.policy,teaching_kind=excluded.teaching_kind;
  if teaching='lab' and not exists(select 1 from public.lab_components where subject_id=item) then
   insert into public.lab_components(subject_id,name) values(item,'Lab session');
  end if;
  delete from public.subject_branches where subject_id=item and not(branch_id=any(branches));
  insert into public.subject_branches select item,unnest(branches) on conflict do nothing;
  if data ? 'lab_groups' then
   delete from public.subject_lab_groups where subject_id=item and not(lab_group_id=any(groups));
   insert into public.subject_lab_groups select item,unnest(groups) on conflict do nothing;
  end if;
  if teaching<>'lecture' or data ? 'linked_subjects' then
   delete from public.subject_links where lecture_id=item and (teaching<>'lecture' or not(part_id=any(links)));
   if teaching='lecture' then insert into public.subject_links select item,unnest(links) on conflict do nothing; end if;
  end if;
  if teaching<>'lecture' and data ? 'parent_lectures' then
   links:=attendx.strings(data,'parent_lectures');
   if exists(select 1 from unnest(links) k where not exists(select 1 from public.subjects s where s.id=k and s.teaching_kind='lecture' and (s.active or exists(select from public.subject_links l where l.lecture_id=k and l.part_id=item))))
    then raise exception 'Select an active lecture'; end if;
   delete from public.subject_links where part_id=item and not(lecture_id=any(links));
   insert into public.subject_links(lecture_id,part_id) select unnest(links),item on conflict do nothing;
  end if;
 when 'lab_components' then
  old_subject := (data->>'subject_id')::uuid;
  if not exists(select 1 from public.subjects where id=old_subject and is_lab)
  then raise exception 'Choose a lab subject'; end if;
  if exists(select 1 from public.lab_components where id=item and subject_id<>old_subject) then raise exception 'A lab component cannot move between subjects'; end if;
  insert into public.lab_components(id,subject_id,name,weight,active) values(item,old_subject,label,coalesce((data->>'weight')::numeric,1),enabled)
  on conflict(id) do update set name=excluded.name,weight=excluded.weight,active=excluded.active;
 else raise exception 'Unsupported catalog';
 end case;
 return item;
end $$;

create or replace function public.admin_enrollment_rule(rule_type text,data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare rule_id uuid:=coalesce(nullif(data->>'id','')::uuid,gen_random_uuid());
 branch_key uuid:=nullif(data->>'branch_id','')::uuid;
 group_key uuid:=nullif(data->>'lab_group_id','')::uuid;
 first_number text:=upper(trim(data->>'first_id')); last_number text;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if rule_type not in ('code','placement') or rule_type is null then raise exception 'Choose a supported rule type'; end if;
 if data->>'delete'='true' then
  if rule_type='code' then delete from public.enrollment_branch_codes where id=rule_id;
  else delete from public.enrollment_placements where id=rule_id; end if;
  return rule_id;
 end if;
 if not exists(select 1 from public.branches where id=branch_key and active) then raise exception 'Choose an active branch'; end if;
 if rule_type='code' then
  insert into public.enrollment_branch_codes(id,prefix,digit_position,digit,branch_id)
  values(rule_id,upper(coalesce(trim(data->>'prefix'),'')),(data->>'digit_position')::int,trim(data->>'digit'),branch_key)
  on conflict(id) do update set prefix=excluded.prefix,digit_position=excluded.digit_position,digit=excluded.digit,branch_id=excluded.branch_id;
 else
  if not exists(select 1 from public.lab_groups where id=group_key and active) then raise exception 'Choose an active lab group'; end if;
  last_number:=coalesce(nullif(upper(trim(data->>'last_id')),''),first_number);
  if first_number<>last_number and exists(select from public.enrollment_placements r
   where r.id<>rule_id and length(first_number)=length(r.first_id) and r.first_id<>r.last_id
    and r.priority=coalesce(nullif(data->>'priority','')::int,0)
    and (r.first_id collate "C")<=last_number and (r.last_id collate "C")>=first_number
    and (r.branch_id<>branch_key or r.lab_group_id<>group_key))
  then raise exception 'These enrollment ranges overlap at the same priority. Adjust the endpoints or give the exception higher priority.'; end if;
  insert into public.enrollment_placements(id,first_id,last_id,branch_id,lab_group_id,priority)
  values(rule_id,first_number,last_number,branch_key,group_key,coalesce(nullif(data->>'priority','')::int,0))
  on conflict(id) do update set first_id=excluded.first_id,last_id=excluded.last_id,branch_id=excluded.branch_id,
   lab_group_id=excluded.lab_group_id,priority=excluded.priority;
 end if;
 return rule_id;
end $$;

create or replace function public.admin_weekly_slot(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare slot_key uuid:=coalesce(nullif(data->>'id','')::uuid,gen_random_uuid());
 first_day date:=nullif(data->>'starts_on','')::date; item uuid;
 payload jsonb:=data-'id'-'starts_on'-'active'-'local_date'-'semester_id'; enabled boolean:=coalesce((data->>'active')::boolean,true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if enabled and (first_day is null or payload->>'subject_id' is null)
  then raise exception 'Choose a subject and a valid first date'; end if;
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
  if first_day>attendx.college_day()+35 then
   if not exists(select from public.weekly_slots where id=slot_key and semester_id is not null)
    then raise exception 'Choose a semester before scheduling more than five weeks ahead'; end if;
   perform attendx.check_plan(slot_key,first_day);
  else perform attendx.fill_weekly_slot(slot_key); end if;
 end if;
 return slot_key;
end $$;

-- Scope the undo fingerprint to plans touched by this publication.
create or replace function attendx.plan_snapshot(term uuid, previous jsonb, added uuid[]) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('v21',encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(w)-'last_error' order by w.id),'[]')::text,'UTF8')),'hex'))
 from public.weekly_slots w where semester_id=term and
 (w.id=any(added) or w.id in (select (p->>'id')::uuid from jsonb_array_elements(previous) p))
$$;
revoke all on function attendx.plan_snapshot(uuid,jsonb,uuid[]) from public,anon,authenticated;

create or replace function public.admin_week_change_status(term uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare j attendx.week_changes;
begin
 perform attendx.require_admin();
 select * into j from attendx.week_changes where term_id=term and undone is null order by published desc limit 1;
 if not found or j.effective<=attendx.college_day() or j.expected<>(case when j.expected ? 'v21' then attendx.plan_snapshot(term,j.previous,j.created) else attendx.week_snapshot(term) end)
 then return '{}'::jsonb; end if;
 return jsonb_build_object('id',j.id,'effective',j.effective,'ended',jsonb_array_length(j.previous),'added',cardinality(j.created));
end $$;

create or replace function public.admin_change_week(term uuid, boundary date, edits jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare t public.semesters; w public.weekly_slots; e jsonb; n jsonb; k uuid; firstday date; lastday date;
 oldplans jsonb:='[]'; added uuid[]:='{}'; changeid uuid;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into t from public.semesters where id=term and closed_at is null for update;
 if not found or boundary is null or boundary<=attendx.college_day() or boundary not between t.starts_on and t.ends_on
 or (extract(isodow from boundary)<>1 and boundary<>t.starts_on)
 then raise exception 'Choose a future Monday within the open semester or its first day.'; end if;
 if edits is null or jsonb_typeof(edits)<>'array' or jsonb_array_length(edits) not between 1 and 400
 then raise exception 'Select 1 to 400 changes.'; end if;
 -- Complete all cuts first so exchanging two time slots is atomic.
 for e in select value from jsonb_array_elements(edits) loop
  if e->>'id' is null then
   if jsonb_typeof(e->'next') is distinct from 'object' then raise exception 'Missing new class'; end if;
   continue;
  end if;
  select * into w from public.weekly_slots where id=(e->>'id')::uuid and semester_id=term and active for update;
  if not found or w.starts_on>=boundary+8-extract(isodow from boundary)::int or coalesce(w.ends_on,t.ends_on)<boundary
    or w.updated_at is distinct from (e->>'updated_at')::timestamptz
    or w.ends_on is distinct from (e->>'ends_on')::date
    or not (e?'next') or jsonb_typeof(e->'next') not in ('null','object')
  then raise exception 'This plan changed or belongs to another week. Refresh and review again.'; end if;
  oldplans:=oldplans||jsonb_build_array(to_jsonb(w));
  perform attendx.cut_plan(w.id,boundary);
  update public.weekly_slots set active=starts_on<boundary,
   ends_on=case when starts_on<boundary then boundary-1 else ends_on end,updated_at=clock_timestamp() where id=w.id;
 end loop;
 for e in select value from jsonb_array_elements(edits) loop
  n:=e->'next';
  if n='null'::jsonb then continue; end if;
  if jsonb_typeof(n) is distinct from 'object' or n?'id' or n?'count_during_exam'
   then raise exception 'Invalid weekly class fields.'; end if;
  firstday:=(n->>'starts_on')::date;
  lastday:=coalesce((e->>'ends_on')::date,t.ends_on);
  if firstday is null or firstday not between boundary and least(boundary+7-extract(isodow from boundary)::int,lastday,t.ends_on)
   or lastday>t.ends_on or nullif(trim(n->>'location'),'') is null
   or n->>'kind' is null or n->>'end_time' is null or n->>'start_time' is null
  then raise exception 'Check the first class date, room and times for the chosen week.'; end if;
  insert into public.weekly_slots(semester_id,starts_on,ends_on,payload)
   values(term,firstday,lastday,n-array['id','active','semester_id','starts_on','local_date','ends_on','count_during_exam','weekly_slot_id'])
   returning id into k;
  added:=array_append(added,k);
 end loop;
 foreach k in array added loop perform attendx.check_plan(k,boundary); end loop;
 insert into attendx.week_changes(term_id,effective,actor,previous,created,expected)
 values(term,boundary,auth.uid(),oldplans,added,attendx.plan_snapshot(term,oldplans,added)) returning id into changeid;
 return changeid;
end $$;

create or replace function public.my_summary(from_day date default null, to_day date default null) returns jsonb
language sql stable set search_path='' as $$
 with history as materialized (
  select h.session_id,h.subject_id,h.component_id,h.kind,h.local_date,h.attendance_status
  from public.attendance_history h where h.student_id=auth.uid() and h.counted
  and (from_day is null or h.local_date>=from_day) and (to_day is null or h.local_date<=to_day)
 ), by_subject as (
  select subject_id,count(*) total,count(*) filter(where attendance_status='present') attended,count(*) filter(where attendance_status='absent') missed
  from history group by subject_id
 ), by_component as (
  select component_id,count(*) total,count(*) filter(where attendance_status='present') attended,count(*) filter(where attendance_status='absent') missed
  from history where component_id is not null group by component_id
 ), by_week as (
  select date_trunc('week',local_date::timestamp)::date week,count(*) total,count(*) filter(where attendance_status='present') attended
  from history group by 1 order by 1 desc
 )
 select jsonb_build_object(
 'total',(select count(*) from history),
 'attended',(select count(*) from history where attendance_status='present'),
 'missed',(select count(*) from history where attendance_status='absent'),
 'subjects',coalesce((select jsonb_agg(to_jsonb(s)||jsonb_build_object('total',coalesce(b.total,0),'attended',coalesce(b.attended,0),'missed',coalesce(b.missed,0)) order by s.name)
   from public.subjects s left join by_subject b on b.subject_id=s.id where b.subject_id is not null
   or exists(select 1 from public.session_roster r join public.class_sessions cs on cs.id=r.session_id where r.student_id=auth.uid() and cs.subject_id=s.id
   and (from_day is null or cs.local_date>=from_day) and (to_day is null or cs.local_date<=to_day))),'[]'),
 'components',coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('total',coalesce(b.total,0),'attended',coalesce(b.attended,0),'missed',coalesce(b.missed,0)) order by c.name)
   from public.lab_components c left join by_component b on b.component_id=c.id where b.component_id is not null
   or exists(select 1 from public.session_roster r join public.class_sessions cs on cs.id=r.session_id where r.student_id=auth.uid() and cs.component_id=c.id
   and (from_day is null or cs.local_date>=from_day) and (to_day is null or cs.local_date<=to_day))),'[]'),
 'weeks',coalesce((select jsonb_agg(to_jsonb(w) order by w.week) from by_week w),'[]'))
$$;
-- Keep closed-semester groupings stable even if the catalog changes later.
create table if not exists attendx.final_links(term uuid primary key references public.semesters on delete cascade, links jsonb not null);
alter table attendx.final_links enable row level security;
revoke all on attendx.final_links from public,anon,authenticated;
insert into attendx.final_links select t.id,coalesce((select jsonb_agg(to_jsonb(l)) from public.subject_links l),'[]') from public.semesters t where closed_at is not null on conflict do nothing;
create or replace function attendx.capture_links() returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into attendx.final_links values(new.id,coalesce((select jsonb_agg(to_jsonb(l)) from public.subject_links l),'[]')) on conflict do nothing;
 return new;
end $$;
revoke all on function attendx.capture_links() from public,anon,authenticated;
drop trigger if exists capture_links_v21 on public.semesters;
create trigger capture_links_v21 after update of closed_at on public.semesters for each row
when (new.closed_at is not null and old.closed_at is null) execute function attendx.capture_links();
create or replace function attendx.combined_subjects(from_day date,to_day date) returns jsonb
language sql stable set search_path='' as $$
with frozen as (
 select f.links from attendx.final_links f join public.semesters t on t.id=f.term
 where from_day>=t.starts_on and to_day<=t.ends_on and t.closed_at is not null limit 1
), links as (
 select lecture_id,part_id from public.subject_links where not exists(select from frozen)
 union all select x.lecture_id,x.part_id from frozen f cross join lateral jsonb_to_recordset(f.links) x(lecture_id uuid,part_id uuid)
), linked as (
 select lecture_id bundle,part_id part from links union select lecture_id,lecture_id from links
), stats as (
 select l.bundle,l.part,s.name,count(*) filter(where h.counted) total,
 count(*) filter(where h.counted and h.attendance_status='present') attended
 from linked l join public.subjects s on s.id=l.part join public.attendance_history h on h.subject_id=l.part
 where h.student_id=auth.uid() and (from_day is null or h.local_date>=from_day) and (to_day is null or h.local_date<=to_day)
 group by l.bundle,l.part,s.name
), totals as (
 select bundle bundle_id,sum(total) total,sum(attended) attended,sum(total-attended) missed,
 string_agg(name,', ' order by name) parts,
 coalesce(jsonb_agg(jsonb_build_object('name',name,'total',total,'attended',attended) order by name)
 filter(where attended*10000<total*(select threshold_bps from public.app_settings)),'[]') risk_parts
 from stats group by bundle
)
select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object('name',s.name,'code',s.code) order by s.name),'[]') from totals t join public.subjects s on s.id=t.bundle_id
$$;
notify pgrst,'reload schema';
commit;
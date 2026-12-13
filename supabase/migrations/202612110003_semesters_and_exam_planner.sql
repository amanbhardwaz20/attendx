begin;

create table public.semesters(
 id uuid primary key default gen_random_uuid(), title text not null check(length(trim(title)) between 1 and 120),
 starts_on date not null, ends_on date not null, closed_at timestamptz,
 check(ends_on>=starts_on and ends_on-starts_on<=366),
 exclude using gist (daterange(starts_on,ends_on,'[]') with &&)
);
create table public.semester_subjects(
 semester_id uuid references public.semesters on delete cascade, subject_id uuid references public.subjects on delete cascade,
 primary key(semester_id,subject_id)
);
create table public.semester_recaps(
 semester_id uuid references public.semesters on delete restrict, student_id uuid references public.profiles on delete restrict,
 report jsonb not null, primary key(semester_id,student_id)
);
create table public.exam_papers(
 id uuid primary key default gen_random_uuid(),
 period_id uuid not null references public.exam_periods on delete cascade,
 subject_id uuid not null references public.subjects on delete restrict,
 exam_date date not null, unique(period_id,subject_id,exam_date)
);
do $$
declare relation text;
begin
 foreach relation in array array['semesters','semester_subjects','semester_recaps','exam_papers'] loop
  execute format('alter table public.%I enable row level security',relation);
  execute format('revoke all on public.%I from public,anon,authenticated',relation);
  execute format('grant select on public.%I to authenticated',relation);
 end loop;
end $$;
create policy semester_read on public.semesters for select to authenticated
 using ((select public.is_admin()) or (select attendx.is_approved_student()));
create policy semester_subject_read on public.semester_subjects for select to authenticated
 using ((select public.is_admin()) or (select attendx.is_approved_student()));
create policy own_semester_recap on public.semester_recaps for select to authenticated
 using (student_id=(select auth.uid()) and (select attendx.is_approved_student()));
create policy exam_paper_read on public.exam_papers for select to authenticated using (
 (select public.is_admin()) or ((select attendx.is_approved_student()) and exists(
 select 1 from public.exam_periods p where p.id=period_id and p.active and exam_date between p.starts_on and p.ends_on))
);
create trigger audit_semester after insert or update on public.semesters for each row execute function attendx.audit();
create trigger audit_exam_paper after insert or update or delete on public.exam_papers for each row execute function attendx.audit();
alter publication supabase_realtime add table public.exam_papers,public.semesters;
alter table public.weekly_slots add column ends_on date;

-- Cancel marked or specially scoped instances without deleting their history.
create function attendx.trim_weekly(slot_key uuid, last_day date) returns void
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions;
begin
 for item in select * from public.class_sessions c where c.weekly_slot_id=slot_key and c.local_date>last_day
 and c.local_date>=attendx.college_day() and c.state='scheduled' loop
  if item.opens_at>clock_timestamp()
   and not item.weekly_override
   and not exists(select 1 from public.attendance a where a.session_id=item.id)
   and not exists(select 1 from public.session_cancellation_branches b where b.session_id=item.id)
   and not exists(select 1 from public.session_cancellation_groups g where g.session_id=item.id) then
   perform attendx.remove_future_class(item.id,false);
  else
   update public.class_sessions set state='cancelled',cancellation_reason='Weekly schedule ended' where id=item.id;
  end if;
 end loop;
end $$;
revoke all on function attendx.trim_weekly(uuid,date) from public,anon,authenticated;

create function public.admin_set_weekly_end(slot_key uuid, last_day date) returns void
language plpgsql security definer set search_path='' as $$
declare item public.weekly_slots;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.weekly_slots where id=slot_key and active;
 if not found or last_day is null or last_day<greatest(item.starts_on,attendx.college_day())
 then raise exception 'Choose a last date on or after the first class and today'; end if;
 if exists(select 1 from public.semesters s where item.starts_on between s.starts_on and s.ends_on
  and (s.closed_at is not null or last_day>s.ends_on))
 then raise exception 'Choose a last date within the open semester'; end if;
 update public.weekly_slots set ends_on=last_day where id=slot_key;
 perform attendx.trim_weekly(slot_key,last_day);
 perform attendx.fill_weekly_slot(slot_key);
end $$;

create function public.admin_save_semester(data jsonb) returns uuid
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
 if previous.id is not null and first_day<>previous.starts_on
 then raise exception 'Keep the original first date when editing a semester'; end if;
 if exists(select 1 from public.semesters s where s.id<>key and daterange(s.starts_on,s.ends_on,'[]') && daterange(first_day,last_day,'[]'))
 then raise exception 'Semester dates overlap another semester'; end if;
 if previous.id is not null and last_day<previous.ends_on and exists(
  select 1 from public.class_sessions c where c.local_date between first_day and previous.ends_on and c.local_date>last_day
  and (c.state='conducted' or exists(select 1 from public.attendance a where a.session_id=c.id)))
 then raise exception 'The last date must include all classes with attendance already recorded'; end if;
 insert into public.semesters(id,title,starts_on,ends_on) values(key,trim(data->>'title'),first_day,last_day)
 on conflict(id) do update set title=excluded.title,ends_on=excluded.ends_on;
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

create function public.admin_close_semester(semester_key uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare term public.semesters; finalized int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into term from public.semesters where id=semester_key for update;
 if not found or term.closed_at is not null or term.ends_on>=attendx.college_day()
 then raise exception 'Finalize an open semester after its last date'; end if;
 if exists(select 1 from public.attendance_correction_requests r join public.class_sessions c on c.id=r.session_id
  where r.status='pending' and c.local_date between term.starts_on and term.ends_on
   and c.state<>'cancelled' and not attendx.exam_attendance_paused(c.local_date,c.count_during_exam))
 then raise exception 'Review pending attendance corrections in Student support before finalizing this semester'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 select r.session_id,r.student_id,'absent',auth.uid()
 from public.session_roster r join public.class_sessions s on s.id=r.session_id
 where s.local_date between term.starts_on and term.ends_on and s.state='scheduled' and r.exclusion is null
 and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam)
 on conflict do nothing;
 update public.class_sessions c set state='conducted'
 where c.local_date between term.starts_on and term.ends_on and c.state='scheduled'
 and not attendx.exam_attendance_paused(c.local_date,c.count_during_exam) and exists(select 1 from public.attendance a where a.session_id=c.id);
 get diagnostics finalized=row_count;
 with marks as materialized (
  select h.student_id,h.subject_id,h.subject_name,h.local_date,h.attendance_status
  from public.attendance_history h where h.local_date between term.starts_on and term.ends_on and h.counted
 ), modules as (
  select student_id,subject_id,max(subject_name) as name,count(*) total,count(*) filter(where attendance_status='present') attended
  from marks group by student_id,subject_id
 ), weeks as (
  select student_id,date_trunc('week',local_date::timestamp)::date as week,count(*) total,count(*) filter(where attendance_status='present') attended
  from marks group by 1,2
 ), totals as (
  select student_id,count(*) total,count(*) filter(where attendance_status='present') attended,count(distinct local_date) days
  from marks group by student_id
 )
 insert into public.semester_recaps(semester_id,student_id,report)
 select semester_key,t.student_id,jsonb_build_object('total',t.total,'attended',t.attended,'days',t.days,
 'subjects',(select jsonb_agg(to_jsonb(m)-'student_id' order by m.name) from modules m where m.student_id=t.student_id),
 'weeks',(select jsonb_agg(to_jsonb(w)-'student_id' order by w.week) from weeks w where w.student_id=t.student_id))
 from totals t;
 update public.semesters set closed_at=now() where id=semester_key;
 return finalized;
end $$;

create function public.admin_exam_paper(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare paper public.exam_papers; period public.exam_periods;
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
 insert into public.exam_papers(period_id,exam_date,subject_id)
 values(period.id,(data->>'exam_date')::date,(data->>'subject_id')::uuid) returning * into paper;
 return paper.id;
end $$;

create function public.admin_delete_exam(period_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 delete from public.exam_periods where id=period_key and starts_on>=attendx.college_day();
 if not found then raise exception 'An exam period with past dates is kept for attendance history'; end if;
end $$;

create function public.admin_exam_class(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare day date:=(data->>'local_date')::date;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not attendx.exam_attendance_paused(day,false) then raise exception 'Choose a published exam date'; end if;
 return attendx.save_class((data-'id')||'{"count_during_exam":true}',false);
end $$;

revoke all on function public.admin_set_weekly_end(uuid,date),public.admin_save_semester(jsonb),public.admin_close_semester(uuid),
 public.admin_exam_paper(jsonb),public.admin_delete_exam(uuid),public.admin_exam_class(jsonb) from public,anon,authenticated;
grant execute on function public.admin_set_weekly_end(uuid,date),public.admin_save_semester(jsonb),public.admin_close_semester(uuid),
 public.admin_exam_paper(jsonb),public.admin_delete_exam(uuid),public.admin_exam_class(jsonb) to authenticated;

create or replace function attendx.fill_weekly_slot(slot_key uuid,strict_errors boolean default true) returns void
language plpgsql security definer set search_path='' as $$
declare slot public.weekly_slots; instance_day date; instance uuid; issue text; now_day date:=attendx.college_day(); cfg public.app_settings;
begin
 select * into slot from public.weekly_slots where id=slot_key and active;
 if not found then return; end if;
 select * into cfg from public.app_settings;
 for instance_day in
  select now_day+n from generate_series(0,42) n
  where (now_day+n)>=slot.starts_on and (slot.ends_on is null or now_day+n<=slot.ends_on)
  and not exists(select 1 from public.semesters t where slot.starts_on between t.starts_on and t.ends_on
   and (t.closed_at is not null or now_day+n>t.ends_on)) and extract(isodow from now_day+n)=extract(isodow from slot.starts_on)
 loop
  if (attendx.exam_attendance_paused(instance_day,false) or ((instance_day+(slot.payload->>'start_time')::time) at time zone cfg.timezone)-make_interval(mins=>cfg.mark_before)<=now())
   or exists(select 1 from attendx.weekly_skips sk where sk.slot_id=slot_key and sk.day=instance_day)
   or exists(select 1 from public.class_sessions c where c.weekly_slot_id=slot_key and c.local_date=instance_day)
  then continue; end if;
  begin
   instance:=attendx.save_class(slot.payload||jsonb_build_object('local_date',instance_day),false);
   update public.class_sessions set weekly_slot_id=slot_key where id=instance;
  exception when others then
   if strict_errors then raise; end if;
   issue:=coalesce(issue,left(instance_day::text||' · '||sqlerrm,300));
  end;
 end loop;
 update public.weekly_slots set last_error=issue where id=slot_key and last_error is distinct from issue;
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



create or replace function public.student_summary(from_day date default null,to_day date default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare term public.semesters;
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if from_day is null and to_day is null then
  select * into term from public.semesters where starts_on<=attendx.college_day() order by starts_on desc limit 1;
  if found then from_day:=term.starts_on; to_day:=term.ends_on; end if;
 end if;
 return public.my_summary(from_day,to_day)||jsonb_build_object('bundles',attendx.combined_subjects(from_day,to_day));
end $$;


create function public.admin_copy_exam_weekday(source_weekday int,target_day date,branch_key uuid default null,group_key uuid default null)
returns int language plpgsql security definer set search_path='' as $$
declare plan public.weekly_slots; branches uuid[]; groups uuid[]; existing uuid; copied int:=0;
 cfg public.app_settings; local_start timestamptz;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if target_day is null or target_day<attendx.college_day() or source_weekday is null or source_weekday not between 1 and 7
  or not attendx.exam_attendance_paused(target_day,false)
 then raise exception 'Select a published exam date and a source weekday'; end if;
 select * into cfg from public.app_settings;
 for plan in select w.* from public.weekly_slots w where w.active
  and extract(isodow from w.starts_on)=source_weekday
  and w.starts_on<=target_day+6 and (w.ends_on is null or w.ends_on>=target_day-6)
  and (branch_key is null or branch_key=any(attendx.strings(w.payload,'branches')))
  and (group_key is null or cardinality(attendx.strings(w.payload,'lab_groups'))=0 or group_key=any(attendx.strings(w.payload,'lab_groups')))
  order by w.payload->>'start_time',w.id loop
   branches:=case when branch_key is null then attendx.strings(plan.payload,'branches') else array[branch_key] end;
   groups:=case when group_key is null then attendx.strings(plan.payload,'lab_groups') else array[group_key] end;
   if cardinality(groups)=0 then
    select coalesce(array_agg(lab_group_id),'{}'::uuid[]) into groups from public.subject_lab_groups
    where subject_id=(plan.payload->>'subject_id')::uuid;
   end if;
   local_start:=((target_day+(plan.payload->>'start_time')::time) at time zone cfg.timezone);
   select c.id into existing from public.class_sessions c where c.state='scheduled' and c.local_date=target_day
    and c.starts_at=local_start and c.ends_at=((target_day+(plan.payload->>'end_time')::time) at time zone cfg.timezone)
    and c.subject_id=(plan.payload->>'subject_id')::uuid and c.weekly_slot_id=plan.id
    and array(select b.branch_id from public.session_branches b where b.session_id=c.id) @> branches
    and array(select b.branch_id from public.session_branches b where b.session_id=c.id) <@ branches
    and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=c.id) @> groups
    and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=c.id) <@ groups;
   if existing is not null then
    update public.class_sessions set count_during_exam=true where id=existing and count_during_exam is not true;
    if found then copied:=copied+1; end if;
   elsif not exists(select 1 from public.class_sessions c where c.local_date=target_day
     and c.count_during_exam is true and c.starts_at=local_start and c.subject_id=(plan.payload->>'subject_id')::uuid
     and c.ends_at=((target_day+(plan.payload->>'end_time')::time) at time zone cfg.timezone)
     and c.kind::text=plan.payload->>'kind' and c.state='scheduled'
     and array(select b.branch_id from public.session_branches b where b.session_id=c.id) @> branches
     and array(select b.branch_id from public.session_branches b where b.session_id=c.id) <@ branches
     and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=c.id) @> groups
     and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=c.id) <@ groups) then
    perform attendx.save_class((plan.payload-'id'-'overlap_reason')||jsonb_build_object('local_date',target_day,
     'count_during_exam',true,'branches',branches,'lab_groups',groups),false);
    copied:=copied+1;
   end if;
 end loop;
 return copied;
end $$;
revoke all on function public.admin_copy_exam_weekday(int,date,uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_copy_exam_weekday(int,date,uuid,uuid) to authenticated;

create function attendx.protect_finalized_semester() returns trigger
language plpgsql security definer set search_path='' as $$
declare session_date date;
begin
 if tg_table_name='class_sessions' then session_date:=old.local_date;
 else select local_date into session_date from public.class_sessions where id=coalesce(new.session_id,old.session_id);
 end if;
 if exists(select 1 from public.semesters t where session_date between t.starts_on and t.ends_on and t.closed_at is not null)
 then raise exception 'Finalized semester records cannot be changed'; end if;
 return coalesce(new,old);
end $$;
revoke all on function attendx.protect_finalized_semester() from public,anon,authenticated;
create trigger closed_semester_class before update or delete on public.class_sessions for each row execute function attendx.protect_finalized_semester();
create trigger closed_semester_attendance before insert or update or delete on public.attendance for each row execute function attendx.protect_finalized_semester();

create or replace function attendx.section_data(section text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare tables text[]:=attendx.backup_tables(section); item text; records jsonb; snapshot jsonb:='{}';
begin
 if tables is null then raise exception 'Choose a supported section'; end if;
 if section='attendance' then
  return jsonb_build_object('public.attendance',coalesce((
   select jsonb_agg(a order by to_jsonb(a)) from public.attendance a
   join public.class_sessions c on c.id=a.session_id
   where not exists(select 1 from public.semesters t where t.closed_at is not null and c.local_date between t.starts_on and t.ends_on)
  ),'[]'::jsonb));
 end if;
 if section='students' then
  return jsonb_build_object('accounts',coalesce((select jsonb_agg(jsonb_build_object(
   'id',p.id,'status',p.status,'maintenance_archived',p.maintenance_archived,'banned_until',u.banned_until,
   'registration_status',r.status) order by p.id)
   from public.profiles p join auth.users u on u.id=p.id
   left join public.registration_requests r on r.student_id=p.id where p.role='student'),'[]'::jsonb));
 end if;
 foreach item in array tables loop
  execute format('select coalesce(jsonb_agg(t order by to_jsonb(t)),''[]''::jsonb) from %s t',item) into records;
  snapshot:=snapshot||jsonb_build_object(item,records);
 end loop;
 return snapshot;
end $$;

create or replace function attendx.reset_section(backup jsonb, confirmation text, save_copy boolean) returns void
language plpgsql security definer set search_path='' as $$
declare audit_setting text:=current_setting('attendx.bulk_maintenance',true); chosen text:=backup->>'section'; tables text[]:=attendx.backup_tables(backup->>'section'); n int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if tables is null or confirmation is distinct from 'RESET '||upper(chosen)
 then raise exception 'Enter the exact reset confirmation'; end if;
 perform attendx.purge_expired_recovery();
 if exists(select 1 from attendx.section_resets r where r.section=chosen)
 then raise exception 'Restore or close the existing reset before starting another'; end if;
 if not save_copy and backup is distinct from public.admin_export_section(chosen)
 then raise exception 'This backup is outdated or does not match the current section. Export a new backup'; end if;
 if chosen='timetable' and exists(select 1 from public.semesters where closed_at is not null)
 then raise exception 'Timetable reset is unavailable while finalized semester history exists. End weekly plans or remove individual future classes instead'; end if;
 if chosen='subjects' and exists(select 1 from public.exam_papers)
 then raise exception 'Subjects used by exam papers cannot be reset. Archive individual subjects instead'; end if;
 if chosen='subjects' and (exists(select 1 from public.class_sessions) or exists(select 1 from public.weekly_slots))
 then raise exception 'Back up and reset Timetable before deleting subjects. Restore Subjects before restoring Timetable'; end if;
 perform set_config('attendx.bulk_maintenance','active',true);
 if chosen='students' then
  update public.profiles set status='rejected',maintenance_archived=true,updated_at=now()
   where role='student' and not maintenance_archived;
  update auth.users u set banned_until='2099-01-01 00:00:00+00',updated_at=now()
   from public.profiles p where p.id=u.id and p.role='student' and p.maintenance_archived;
  update public.registration_requests r set status='rejected'
   from public.profiles p where p.id=r.student_id and p.maintenance_archived and r.status<>'rejected';
 elsif chosen='attendance' then
  delete from public.attendance a using public.class_sessions c where c.id=a.session_id
  and not exists(select 1 from public.semesters t where t.closed_at is not null and c.local_date between t.starts_on and t.ends_on);
 else
  for n in reverse cardinality(tables)..1 loop
   execute format('delete from %s',tables[n]);
  end loop;
  if chosen='holidays' then perform attendx.refresh_holiday_rosters(); end if;
 end if;
 perform set_config('attendx.bulk_maintenance',coalesce(audit_setting,''),true);
 insert into attendx.section_resets(section,backup_digest,reset_digest,reset_at,expires_at,saved_backup)
 select chosen,attendx.backup_digest(backup),attendx.backup_digest(attendx.section_data(chosen)),stamp,
  stamp+interval '24 hours',case when save_copy then backup end from (select clock_timestamp() as stamp) recorded;
 insert into public.admin_audit_logs(actor,action,entity) values(auth.uid(),'reset_section',chosen);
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
  from history group by 1 order by 1 desc limit 12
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

create function public.admin_end_weekly_schedule(last_day date,branch_key uuid default null,group_key uuid default null)
returns integer language plpgsql security definer set search_path='' as $$
declare item uuid; changed int:=0;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if last_day is null or last_day<attendx.college_day() then raise exception 'Choose today or a future date'; end if;
 for item in update public.weekly_slots w set ends_on=last_day
  where w.active and w.starts_on<=last_day and (w.ends_on is null or w.ends_on>last_day)
  and (branch_key is null or branch_key=any(attendx.strings(w.payload,'branches')))
  and (group_key is null or cardinality(attendx.strings(w.payload,'lab_groups'))=0 or group_key=any(attendx.strings(w.payload,'lab_groups')))
  returning w.id
 loop
  perform attendx.trim_weekly(item,last_day);
  changed:=changed+1;
 end loop;
 return changed;
end $$;
revoke all on function public.admin_end_weekly_schedule(date,uuid,uuid) from public,anon,authenticated;
grant execute on function public.admin_end_weekly_schedule(date,uuid,uuid) to authenticated;

create or replace function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Choose an attendance status and enter a reason'; end if;
 perform pg_advisory_xact_lock_shared(874623,1);
 if exists(select 1 from public.class_sessions c join public.semesters t
  on c.local_date between t.starts_on and t.ends_on where c.id=session_key and t.closed_at is not null)
 then raise exception 'This semester is finalized and its attendance is locked'; end if;
 if not exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
  where r.session_id=session_key and r.student_id=auth.uid() and r.exclusion is null
  and s.state<>'cancelled' and s.local_date<attendx.college_day()
  and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam))
 then raise exception 'Corrections can be requested for eligible past sessions only'; end if;
 insert into public.attendance_correction_requests(session_id,student_id,desired_status,reason)
 values(session_key,auth.uid(),new_status,trim(explanation))
 on conflict(session_id,student_id) where status='pending' do update set desired_status=excluded.desired_status,reason=excluded.reason;
end $$;

notify pgrst, 'reload schema';
commit;

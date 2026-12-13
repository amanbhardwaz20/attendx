begin;

create table public.exam_periods(
 id uuid primary key default gen_random_uuid(),
 title text not null check(length(trim(title)) between 1 and 120),
 starts_on date not null,
 ends_on date not null,
 details text not null default '' check(length(details)<=2000),
 active boolean not null default true,
 updated_at timestamptz not null default now(),
 check(ends_on>=starts_on and ends_on-starts_on<=90),
 exclude using gist (daterange(starts_on,ends_on,'[]') with &&) where (active)
);
alter table public.exam_periods enable row level security;
revoke all on public.exam_periods from public,anon,authenticated;
grant select on public.exam_periods to authenticated;
create policy exam_period_read on public.exam_periods for select to authenticated
 using ((select public.is_admin()) or (active and (select attendx.is_approved_student())));
create trigger audit_row after insert or update or delete on public.exam_periods
 for each row execute function attendx.audit();
alter publication supabase_realtime add table public.exam_periods;

-- Nullable for compatibility with timetable snapshots exported before this field existed.
alter table public.class_sessions add column count_during_exam boolean;

create function attendx.exam_attendance_paused(day date, class_override boolean) returns boolean
language sql stable security definer set search_path='' as $$
 select class_override is not true and exists(
  select 1 from public.exam_periods e where e.active and daterange(e.starts_on,e.ends_on,'[]') @> day
 )
$$;
revoke all on function attendx.exam_attendance_paused(date,boolean) from public,anon,authenticated;
grant execute on function attendx.exam_attendance_paused(date,boolean) to authenticated;

create function public.admin_exam_period(data jsonb) returns uuid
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
 if enabled and exists(
  select 1 from public.exam_periods e where e.active and e.id<>period_id
   and daterange(e.starts_on,e.ends_on,'[]') && daterange(first_day,last_day,'[]')
 ) then raise exception 'This overlaps another exam period. Edit that period or choose different dates'; end if;
 insert into public.exam_periods(id,title,starts_on,ends_on,details,active) values(period_id,caption,first_day,last_day,notes,enabled)
 on conflict(id) do update set title=excluded.title,starts_on=excluded.starts_on,ends_on=excluded.ends_on,
  details=excluded.details,active=excluded.active,updated_at=now();
 return period_id;
end $$;

create function public.admin_exam_class_attendance(session_key uuid, enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if enabled is null then raise exception 'Choose whether this class counts during exams'; end if;
 update public.class_sessions set count_during_exam=case when enabled then true end
  where id=session_key and state='scheduled' and local_date>=attendx.college_day();
 if not found then raise exception 'Choose a scheduled class dated today or later'; end if;
end $$;
revoke all on function public.admin_exam_period(jsonb),public.admin_exam_class_attendance(uuid,boolean) from public,anon,authenticated;
grant execute on function public.admin_exam_period(jsonb),public.admin_exam_class_attendance(uuid,boolean) to authenticated;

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


create or replace view public.attendance_history with (security_invoker=true) as
 select r.session_id,r.student_id,r.branch_id,r.lab_group_id,s.subject_id,s.component_id,s.kind,s.local_date,
 s.starts_at,s.ends_at,s.opens_at,s.closes_at,s.location,s.teacher,s.state,
 attendx.projected_status(s.state,r.exclusion,case when not exam.paused then a.status end) as attendance_status,
 s.state<>'cancelled' and r.exclusion is null and a.status is not null and not exam.paused
 and (s.state='conducted' or s.ends_at<=now()) as counted,
 a.recorded_at,sub.name as subject_name,sub.code as subject_code,comp.name as component_name,
 (select string_agg(b.name,' + ' order by b.name) from public.session_branches sb join public.branches b on b.id=sb.branch_id where sb.session_id=s.id) branches,
 (select string_agg(g.name,', ' order by g.name) from public.session_lab_groups sg join public.lab_groups g on g.id=sg.lab_group_id where sg.session_id=s.id) lab_groups,
 s.local_date=public.attendx_today() and s.state<>'cancelled' and r.exclusion is null and not exam.paused as can_mark,
 exam.paused and s.state<>'cancelled' and r.exclusion is null as exam_excluded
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


create or replace function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Choose an attendance status and enter a reason'; end if;
 perform pg_advisory_xact_lock_shared(874623,1);
 if not exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
  where r.session_id=session_key and r.student_id=auth.uid() and r.exclusion is null
  and s.state<>'cancelled' and s.local_date<attendx.college_day()
  and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam))
 then raise exception 'Corrections can be requested for eligible past sessions only'; end if;
 insert into public.attendance_correction_requests(session_id,student_id,desired_status,reason)
 values(session_key,auth.uid(),new_status,trim(explanation))
 on conflict(session_id,student_id) where status='pending' do update set desired_status=excluded.desired_status,reason=excluded.reason;
end $$;

create or replace function public.admin_correct(session_key uuid, student_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Provide a valid status and correction reason'; end if;
 if not exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
  where r.session_id=session_key and r.student_id=student_key and s.state<>'cancelled'
  and s.local_date<=attendx.college_day() and r.exclusion is null
  and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam))
 then raise exception 'Choose an eligible student and a past or current class'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by,correction_reason)
 values(session_key,student_key,new_status,auth.uid(),trim(explanation))
 on conflict(session_id,student_id) do update set status=excluded.status,recorded_by=excluded.recorded_by,
 correction_reason=excluded.correction_reason,updated_at=now();
end $$;


create or replace function public.admin_finalize(session_key uuid) returns int
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions; inserted int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found or item.state<>'scheduled' or item.local_date>=attendx.college_day()
 then raise exception 'A scheduled session can be finalized after the class date'; end if;
 if attendx.exam_attendance_paused(item.local_date,item.count_during_exam)
 then raise exception 'Attendance is paused for this class during exams'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 select r.session_id,r.student_id,'absent',auth.uid() from public.session_roster r where r.session_id=session_key and r.exclusion is null
 on conflict do nothing;
 get diagnostics inserted=row_count;
 update public.class_sessions set state='conducted' where id=session_key;
 perform attendx.issue_warning(session_key);
 return inserted;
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
  and (s.state='conducted' or s.ends_at<=now()) group by r.student_id
 )
 select jsonb_build_object('students',(select count(*) from public.profiles where role='student' ),
 'branches',(select count(*) from public.branches where active),'groups',(select count(*) from public.lab_groups where active),
 'sessions',(select count(*) from public.class_sessions where local_date=day and state<>'cancelled' and not attendx.exam_attendance_paused(local_date,count_during_exam)),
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
 and (s.state='conducted' or s.ends_at<=now()) and s.local_date between from_day and to_day
 and (dimension<>'combined' or scope.participants>1)
 ), grouped as (select bucket,count(*) n,count(*) filter(where status='present') y,count(*) filter(where status='absent') m from rows group by bucket)
 select bucket,n,y,m,round(100.0*y/n,2) from grouped
 where not below_only or y*10000<n*(select threshold_bps from public.app_settings)
 order by bucket;
end $$;


notify pgrst, 'reload schema';
commit;

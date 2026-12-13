begin;
create function public.is_admin() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles where id=auth.uid() and role='super_admin' and status='approved')
$$;
create function attendx.require_admin() returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.is_admin() then raise exception 'Administrator access required' using errcode='42501'; end if;
end $$;
create function attendx.strings(data jsonb, field text) returns uuid[] language sql immutable set search_path='' as $$
 select coalesce(array_agg(distinct value::uuid),'{}'::uuid[]) from jsonb_array_elements_text(coalesce(data->field,'[]'))
$$;
create function attendx.schedule_lock() returns void language sql set search_path='' as $$
 select pg_advisory_xact_lock(874623,1)
$$;
create function attendx.event_matches(event_key uuid, branch_key uuid, lab_key uuid) returns boolean
language sql stable set search_path='' as $$
 select coalesce((select e.active and (e.college_wide or exists(select 1 from public.event_branches b where b.event_id=e.id and b.branch_id=branch_key)
 or exists(select 1 from public.event_lab_groups g where g.event_id=e.id and g.lab_group_id=lab_key))
 from public.college_events e where e.id=event_key),false)
$$;
create function attendx.holiday(day date, branch_key uuid, lab_key uuid) returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from public.college_events e where e.event_date=day and attendx.event_matches(e.id,branch_key,lab_key))
$$;
create function attendx.exclusion_for(session_key uuid, day date, branch_key uuid, lab_key uuid)
returns public.attendance_state language sql stable set search_path='' as $$
 select case
 when exists(select 1 from public.session_cancellation_branches where session_id=session_key and branch_id=branch_key)
   or exists(select 1 from public.session_cancellation_groups where session_id=session_key and lab_group_id=lab_key)
   then 'cancelled'::public.attendance_state
 when attendx.holiday(day,branch_key,lab_key) then 'holiday'::public.attendance_state
 end
$$;
create function attendx.refresh_student(student_key uuid) returns void language sql set search_path='' as $$
 insert into public.session_roster(session_id,student_id,branch_id,lab_group_id,exclusion)
 select s.id,p.id,p.branch_id,p.lab_group_id,
 attendx.exclusion_for(s.id,s.local_date,p.branch_id,p.lab_group_id)
 from public.profiles p join public.session_branches b on b.branch_id=p.branch_id
 join public.class_sessions s on s.id=b.session_id
 join auth.users u on u.id=p.id
 where p.id=student_key and p.status='approved' and p.role='student' and u.email_confirmed_at is not null
 and s.state='scheduled' and s.opens_at>now()
 and (not exists(select 1 from public.session_lab_groups where session_id=s.id)
      or exists(select 1 from public.session_lab_groups where session_id=s.id and lab_group_id=p.lab_group_id))
 on conflict do nothing
$$;
create function attendx.register_user() returns trigger language plpgsql security definer set search_path='' as $$
declare m jsonb := coalesce(new.raw_user_meta_data,'{}'); cfg public.app_settings;
 branch_key uuid; group_key uuid; decision public.approval_state;
begin
 -- Dashboard-created accounts without student metadata have no application access.
 if not (m ?| array['full_name','enrollment','branch_id','lab_group_id']) then return new; end if;
 perform attendx.schedule_lock();
 select * into strict cfg from public.app_settings;
 if new.email is null or (cfg.email_domain is not null and split_part(lower(new.email),'@',2)<>cfg.email_domain) then
  raise exception 'Use an approved college email address';
 end if;
 branch_key := (m->>'branch_id')::uuid; group_key := (m->>'lab_group_id')::uuid;
 if not exists(select 1 from public.branches where id=branch_key and active)
 or not exists(select 1 from public.lab_groups where id=group_key and active) then raise exception 'Choose an active branch and lab group'; end if;
 decision := case when cfg.approval_required then 'pending' else 'approved' end;
 insert into public.profiles(id,full_name,email,enrollment,branch_id,lab_group_id,status)
 values(new.id,trim(m->>'full_name'),lower(new.email),upper(trim(m->>'enrollment')),branch_key,group_key,decision);
 insert into public.registration_requests(student_id,status) values(new.id,decision);
 if new.email_confirmed_at is not null then perform attendx.refresh_student(new.id); end if;
 return new;
end $$;
create trigger attendx_new_auth_user after insert on auth.users for each row execute function attendx.register_user();

create function attendx.confirm_user() returns trigger language plpgsql security definer set search_path='' as $$
declare domain text;
begin
 perform attendx.schedule_lock();
 select email_domain into domain from public.app_settings;
 if exists(select 1 from public.profiles where id=new.id and role='student') then
  if new.email is null or (domain is not null and split_part(lower(new.email),'@',2)<>domain) then raise exception 'Use an approved college email address'; end if;
  update public.profiles set email=lower(new.email),updated_at=now() where id=new.id and email is distinct from lower(new.email);
 end if;
 if new.email_confirmed_at is not null then perform attendx.refresh_student(new.id); end if;
 return new;
end $$;
create trigger attendx_confirm_auth_user after update of email_confirmed_at,email on auth.users
 for each row when (old.email_confirmed_at is distinct from new.email_confirmed_at or old.email is distinct from new.email)
 execute function attendx.confirm_user();

create function public.update_my_name(new_name text) returns void language plpgsql security definer set search_path='' as $$
begin
 update public.profiles set full_name=trim(new_name),updated_at=now() where id=auth.uid();
 if not found then raise exception 'Profile unavailable' using errcode='42501'; end if;
end $$;

create function public.admin_decide(student_key uuid, decision public.approval_state, explanation text default null) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if decision is null or decision='pending' or (decision='rejected' and coalesce(length(trim(explanation)),0)<3)
 or coalesce(length(explanation),0)>500 then raise exception 'Choose a decision and include a rejection reason'; end if;
 update public.profiles set status=decision,updated_at=now() where id=student_key and role='student';
 if not found then raise exception 'Student not found'; end if;
 update public.registration_requests set status=decision,decided_at=now(),decided_by=auth.uid(),reason=explanation where student_id=student_key;
 if decision='approved' then perform attendx.refresh_student(student_key);
 else
  delete from public.session_roster r using public.class_sessions s where r.student_id=student_key
   and r.session_id=s.id and s.state='scheduled' and s.opens_at>now();
 end if;
 insert into public.notifications(student_id,category,title,body)
 values(student_key,'registration','Registration '||decision::text,coalesce(explanation,'Your registration has been reviewed.'));
end $$;

create function public.admin_assign_student(student_key uuid, branch_key uuid, group_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from public.branches where id=branch_key and active)
 or not exists(select 1 from public.lab_groups where id=group_key and active) then raise exception 'Choose an active branch and lab group'; end if;
 update public.profiles set branch_id=branch_key,lab_group_id=group_key,updated_at=now() where id=student_key and role='student';
 if not found then raise exception 'Student not found'; end if;
 delete from public.session_roster r using public.class_sessions s where r.student_id=student_key and r.session_id=s.id
 and s.state='scheduled' and s.opens_at>now();
 perform attendx.refresh_student(student_key);
 insert into public.notifications(student_id,category,title,body) values(student_key,'timetable','Class assignment updated','Open your timetable to see your updated class assignment.');
end $$;

create function public.admin_catalog(resource text, data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare item uuid := coalesce((data->>'id')::uuid,gen_random_uuid()); label text := trim(data->>'name');
 enabled boolean := coalesce((data->>'active')::boolean,true); branches uuid[]; old_subject uuid;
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
  if exists(select 1 from public.class_sessions where subject_id=item) and
     exists(select 1 from public.subjects where id=item and is_lab is distinct from coalesce((data->>'is_lab')::boolean,false))
  then raise exception 'A scheduled subject cannot change its type'; end if;
  insert into public.subjects(id,name,code,active,is_lab,policy)
  values(item,label,upper(trim(data->>'code')),enabled,coalesce((data->>'is_lab')::boolean,false),coalesce((data->>'policy')::public.lab_policy,'by_session'))
  on conflict(id) do update set name=excluded.name,code=excluded.code,active=excluded.active,is_lab=excluded.is_lab,policy=excluded.policy;
  delete from public.subject_branches where subject_id=item and not(branch_id=any(branches));
  insert into public.subject_branches select item,unnest(branches) on conflict do nothing;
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

create function public.admin_mapping(branch_key uuid, groups uuid[]) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if groups is null or not exists(select 1 from public.branches where id=branch_key) then raise exception 'Choose a branch and supply its lab groups'; end if;
 delete from public.branch_lab_groups where branch_id=branch_key and not(lab_group_id=any(groups));
 insert into public.branch_lab_groups(branch_id,lab_group_id) select branch_key,unnest(groups) on conflict do nothing;
end $$;

create function public.admin_settings(data jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from pg_timezone_names where name=data->>'timezone') then raise exception 'Enter a valid IANA time zone'; end if;
 update public.app_settings set timezone=data->>'timezone',threshold_bps=(data->>'threshold_bps')::int,
  approval_required=(data->>'approval_required')::boolean,email_domain=nullif(lower(trim(data->>'email_domain')),''),
  mark_before=(data->>'mark_before')::int,mark_after=(data->>'mark_after')::int,updated_at=now();
end $$;

create function attendx.scope_valid(branches uuid[], groups uuid[]) returns boolean language sql stable set search_path='' as $$
 select (select count(*) from public.branches b where b.id=any($1) and b.active)=cardinality($1)
 and (select count(*) from public.lab_groups g where g.id=any($2) and g.active)=cardinality($2)
$$;
create function attendx.overlaps(session_key uuid, start_time timestamptz, end_time timestamptz, branches uuid[], groups uuid[])
returns boolean language sql stable set search_path='' as $$
 select exists(
 select 1 from public.class_sessions s where s.id<>session_key and s.state='scheduled'
 and tstzrange(s.starts_at,s.ends_at,'[)') && tstzrange(start_time,end_time,'[)')
 and exists(select 1 from public.session_branches b where b.session_id=s.id and b.branch_id=any(branches))
 and (cardinality(groups)=0 or not exists(select 1 from public.session_lab_groups g where g.session_id=s.id)
 or exists(select 1 from public.session_lab_groups g where g.session_id=s.id and g.lab_group_id=any(groups))))
$$;

create function public.admin_save_session(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare session_key uuid := coalesce((data->>'id')::uuid,gen_random_uuid()); subject_key uuid := (data->>'subject_id')::uuid;
 component_key uuid := (data->>'component_id')::uuid; session_type public.session_kind := (data->>'kind')::public.session_kind;
 branches uuid[] := attendx.strings(data,'branches'); groups uuid[] := attendx.strings(data,'lab_groups');
 start_time timestamptz; end_time timestamptz; day date := (data->>'local_date')::date;
 cfg public.app_settings; existing public.class_sessions; overrides boolean;
 prior_audience uuid[]; opening timestamptz;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into cfg from public.app_settings;
 start_time := (day + (data->>'start_time')::time) at time zone cfg.timezone;
 end_time := (day + (data->>'end_time')::time) at time zone cfg.timezone;
 opening := start_time - make_interval(mins=>cfg.mark_before);
 if day is null or opening<=now() or end_time<=start_time then raise exception 'Schedule a future session with an end time after its start'; end if;
 if cardinality(branches)=0 or not attendx.scope_valid(branches,groups) then raise exception 'Select active participating branches and groups'; end if;
 if not exists(select 1 from public.subjects where id=subject_key and active and is_lab=(session_type='lab')) then raise exception 'Select an active subject of the correct type'; end if;
 if exists(select 1 from public.subject_branches where subject_id=subject_key)
 and exists(select 1 from unnest(branches) b(id) where not exists(select 1 from public.subject_branches where subject_id=subject_key and branch_id=b.id))
 then raise exception 'Subject is unavailable for one of the selected branches'; end if;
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
 insert into public.class_sessions(id,subject_id,component_id,kind,local_date,starts_at,ends_at,opens_at,closes_at,location,teacher)
 values(session_key,subject_key,component_key,session_type,day,start_time,end_time,opening,end_time+make_interval(mins=>cfg.mark_after),
 trim(data->>'location'),coalesce(trim(data->>'teacher'),''))
 on conflict(id) do update set subject_id=excluded.subject_id,component_id=excluded.component_id,kind=excluded.kind,
 local_date=excluded.local_date,starts_at=excluded.starts_at,ends_at=excluded.ends_at,opens_at=excluded.opens_at,
 closes_at=excluded.closes_at,location=excluded.location,teacher=excluded.teacher;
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
 insert into public.notifications(student_id,category,title,body)
 select id,'timetable',case when existing.id is null then 'New class scheduled' else 'Class timetable changed' end,
 (select name from public.subjects where id=subject_key)||' · '||day::text
 from (select student_id as id from public.session_roster where session_id=session_key union select unnest(prior_audience)) audience;
 return session_key;
end $$;

create function public.admin_repeat_session(data jsonb, repeats int) returns uuid[]
language plpgsql security definer set search_path='' as $$
declare result uuid[] := '{}'; occurrence int;
begin
 perform attendx.require_admin();
 if repeats is null or repeats not between 1 and 30 or data ? 'id' then raise exception 'Select 1 to 30 weekly occurrences for a new session'; end if;
 for occurrence in 0..repeats-1 loop
  result := array_append(result,public.admin_save_session(data||jsonb_build_object('local_date',(data->>'local_date')::date + occurrence*7)));
 end loop;
 return result;
end $$;

create function public.admin_holiday(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare holiday_key uuid := gen_random_uuid(); day date := (data->>'event_date')::date;
 branches uuid[] := attendx.strings(data,'branches'); groups uuid[] := attendx.strings(data,'lab_groups');
 all_students boolean := coalesce((data->>'college_wide')::boolean,false); label text := trim(data->>'title'); cfg public.app_settings;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into cfg from public.app_settings;
 if day is null or day<(now() at time zone cfg.timezone)::date
 or (not all_students and cardinality(branches)+cardinality(groups)=0) or not attendx.scope_valid(branches,groups)
 then raise exception 'Choose today or a future date and an active audience'; end if;
 insert into public.college_events(id,title,event_date,description,college_wide)
 values(holiday_key,label,day,coalesce(data->>'description',''),all_students);
 insert into public.event_branches select holiday_key,unnest(branches);
 insert into public.event_lab_groups select holiday_key,unnest(groups);
 update public.session_roster r set exclusion='holiday' from public.class_sessions s
 where r.session_id=s.id and s.local_date=day and s.state='scheduled' and r.exclusion is null
 and attendx.event_matches(holiday_key,r.branch_id,r.lab_group_id);
 insert into public.notifications(student_id,category,title,body)
 select p.id,'holiday',label,day::text||' · '||coalesce(data->>'description','')
 from public.profiles p where p.role='student' and p.status='approved' and attendx.event_matches(holiday_key,p.branch_id,p.lab_group_id);
 return holiday_key;
end $$;

create function public.admin_remove_holiday(holiday_key uuid) returns void
language plpgsql security definer set search_path='' as $$
declare selection public.college_events; cfg public.app_settings;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into selection from public.college_events where id=holiday_key and active;
 select * into cfg from public.app_settings;
 if selection.id is null or selection.event_date<=(now() at time zone cfg.timezone)::date
 or exists(select 1 from public.class_sessions where local_date=selection.event_date and opens_at<=now())
 then raise exception 'Only future holidays may be withdrawn'; end if;
 insert into public.notifications(student_id,category,title,body)
 select p.id,'holiday','Holiday withdrawn',selection.title||' · '||selection.event_date::text
 from public.profiles p where p.role='student' and p.status='approved' and attendx.event_matches(holiday_key,p.branch_id,p.lab_group_id);
 update public.college_events set active=false where id=holiday_key;
 update public.session_roster r set exclusion=null from public.class_sessions s
 where r.session_id=s.id and s.local_date=selection.event_date and s.state='scheduled' and r.exclusion='holiday'
 and not attendx.holiday(s.local_date,r.branch_id,r.lab_group_id);
end $$;

create function public.admin_cancel_sessions(session_keys uuid[], day date, branches uuid[], groups uuid[], explanation text) returns int
language plpgsql security definer set search_path='' as $$
declare changed int := 0; item public.class_sessions; scoped boolean; updated_count int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 branches:=coalesce(branches,'{}'); groups:=coalesce(groups,'{}'); session_keys:=coalesce(session_keys,'{}');
 scoped:=cardinality(branches)+cardinality(groups)>0;
 if coalesce(length(trim(explanation)),0) not between 3 and 500 or (cardinality(session_keys)=0 and (day is null or not scoped))
 then raise exception 'Choose sessions or a dated audience and enter a cancellation reason'; end if;
 for item in select s.* from public.class_sessions s where s.state='scheduled'
  and (s.id=any(session_keys) or (cardinality(session_keys)=0 and s.local_date=day))
  and (not scoped
   or exists(select 1 from public.session_branches b where b.session_id=s.id and b.branch_id=any(branches))
   or (cardinality(groups)>0 and (not exists(select 1 from public.session_lab_groups g where g.session_id=s.id)
       or exists(select 1 from public.session_lab_groups g where g.session_id=s.id and g.lab_group_id=any(groups)))))
  order by s.id for update
 loop
  if not scoped then
   update public.class_sessions set state='cancelled',cancellation_reason=explanation where id=item.id;
  else
   insert into public.session_cancellation_branches
   select item.id,b.branch_id,trim(explanation) from public.session_branches b
   where b.session_id=item.id and b.branch_id=any(branches) on conflict do nothing;
   insert into public.session_cancellation_groups
   select item.id,g.id,trim(explanation) from public.lab_groups g where g.id=any(groups)
   and (not exists(select 1 from public.session_lab_groups sg where sg.session_id=item.id)
    or exists(select 1 from public.session_lab_groups sg where sg.session_id=item.id and sg.lab_group_id=g.id))
   on conflict do nothing;
  end if;
  with affected as (
   update public.session_roster set exclusion='cancelled' where session_id=item.id and exclusion is distinct from 'cancelled'
   and (not scoped or branch_id=any(branches) or lab_group_id=any(groups))
   returning student_id
  )
  insert into public.notifications(student_id,category,title,body)
  select student_id,'cancellation','Class cancelled',item.local_date::text||' · '||explanation from affected;
  get diagnostics updated_count=row_count;
  if scoped and updated_count>0 then
   insert into public.admin_audit_logs(actor,action,entity,record_key,after_data)
   values(auth.uid(),'cancel_audience','class_sessions',item.id::text,jsonb_build_object('reason',explanation,'branches',branches,'lab_groups',groups));
  end if;
  changed:=changed+1;
 end loop;
 return changed;
end $$;

create function public.mark_attendance(session_key uuid) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare student_key uuid:=auth.uid(); item public.class_sessions; stamp timestamptz;
begin
 perform pg_advisory_xact_lock_shared(874623,1);
 if not exists(select 1 from public.profiles p join auth.users u on u.id=p.id where p.id=student_key and p.role='student'
 and p.status='approved' and u.email_confirmed_at is not null) then raise exception 'An approved, verified student account is required' using errcode='42501'; end if;
 select * into item from public.class_sessions where id=session_key for share;
 if not found or not exists(select 1 from public.session_roster where session_id=session_key and student_id=student_key and exclusion is null)
 then raise exception 'You are not eligible for this session' using errcode='42501'; end if;
 select recorded_at into stamp from public.attendance where session_id=session_key and student_id=student_key and status='present';
 if found then return stamp; end if;
 if item.state<>'scheduled' or clock_timestamp()<item.opens_at or clock_timestamp()>item.closes_at
 then raise exception 'The attendance window is closed'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by) values(session_key,student_key,'present',student_key)
 on conflict do nothing returning recorded_at into stamp;
 if stamp is null then
  select recorded_at into stamp from public.attendance where session_id=session_key and student_id=student_key and status='present';
 end if;
 return stamp;
end $$;

create function attendx.projected_status(global_state public.session_state, exclusion public.attendance_state, recorded public.attendance_state)
returns public.attendance_state language sql immutable set search_path='' as $$
 select case when global_state='cancelled' then 'cancelled'::public.attendance_state else coalesce(exclusion,recorded,'pending') end
$$;
create function attendx.issue_warning(session_key uuid) returns void language sql set search_path='' as $$
 insert into public.notifications(student_id,category,title,body)
 select recent.student_id,'warning','Attendance below the minimum',
 'Your overall attendance is '||round(100.0*count(*) filter(where a.status='present')/count(*),1)::text||'%.'
 from public.session_roster recent join public.session_roster r on r.student_id=recent.student_id
 join public.class_sessions s on s.id=r.session_id and s.state='conducted'
 join public.attendance a on a.session_id=r.session_id and a.student_id=r.student_id
 where recent.session_id=session_key and recent.exclusion is null and r.exclusion is null
 and not exists(select 1 from public.notifications n where n.student_id=r.student_id and n.category='warning' and n.created_at >= now()-interval '7 days')
 group by recent.student_id
 having count(*) filter(where a.status='present')*10000 < (select threshold_bps from public.app_settings)*count(*)
$$;
create function public.admin_finalize(session_key uuid) returns int
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions; inserted int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found or item.state<>'scheduled' or clock_timestamp()<item.closes_at
 then raise exception 'A scheduled session can be finalized after its marking window closes'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 select r.session_id,r.student_id,'absent',auth.uid() from public.session_roster r where r.session_id=session_key and r.exclusion is null
 on conflict do nothing;
 get diagnostics inserted=row_count;
 update public.class_sessions set state='conducted' where id=session_key;
 perform attendx.issue_warning(session_key);
 return inserted;
end $$;

create function public.admin_correct(session_key uuid, student_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Provide a valid status and correction reason'; end if;
 if not exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
 where r.session_id=session_key and r.student_id=student_key and s.state='conducted' and r.exclusion is null)
 then raise exception 'Corrections require a conducted session and an eligible student'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by,correction_reason)
 values(session_key,student_key,new_status,auth.uid(),trim(explanation))
 on conflict(session_id,student_id) do update set status=excluded.status,recorded_by=excluded.recorded_by,
 correction_reason=excluded.correction_reason,updated_at=now();
 perform attendx.issue_warning(session_key);
end $$;

create function public.admin_publish(data jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare announcement_key uuid:=gen_random_uuid(); branches uuid[]:=attendx.strings(data,'branches'); groups uuid[]:=attendx.strings(data,'lab_groups');
 label text:=trim(data->>'title'); message text:=trim(data->>'body'); all_students boolean:=coalesce((data->>'everyone')::boolean,false);
 inbox_only boolean:=coalesce((data->>'inbox_only')::boolean,false);
begin
 perform attendx.require_admin();
 if (not all_students and cardinality(branches)+cardinality(groups)=0) or not attendx.scope_valid(branches,groups)
 or coalesce(length(label),0) not between 1 and 120 or coalesce(length(message),0) not between 1 and 4000
 then raise exception 'Enter a title, message and active audience'; end if;
 if not inbox_only then
  insert into public.announcements(id,title,body,author) values(announcement_key,label,message,auth.uid());
  if all_students then insert into public.announcement_targets(announcement_id) values(announcement_key);
  else
   insert into public.announcement_targets(announcement_id,branch_id) select announcement_key,unnest(branches);
   insert into public.announcement_targets(announcement_id,lab_group_id) select announcement_key,unnest(groups);
  end if;
 end if;
 insert into public.notifications(student_id,category,title,body,announcement_id)
 select id,case when inbox_only then 'notice' else 'announcement' end,label,message,case when not inbox_only then announcement_key end
 from public.profiles where role='student' and status='approved' and (all_students or branch_id=any(branches) or lab_group_id=any(groups));
 if inbox_only then
  insert into public.admin_audit_logs(actor,action,entity,record_key,after_data)
  values(auth.uid(),'publish','notifications',announcement_key::text,data);
 end if;
 return announcement_key;
end $$;

create function public.read_notification(notification_key uuid) returns void language sql security definer set search_path='' as $$
 update public.notifications set read_at=coalesce(read_at,now()) where id=notification_key and student_id=auth.uid()
$$;
create function public.register_push(device_token text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='student' and status='approved')
 then raise exception 'Approved student required' using errcode='42501'; end if;
 insert into public.push_devices(token,student_id) values(device_token,auth.uid())
 on conflict(token) do update set student_id=excluded.student_id,updated_at=now();
end $$;
create function public.unregister_push(device_token text) returns void language sql security definer set search_path='' as $$
 delete from public.push_devices where token=device_token and student_id=auth.uid()
$$;
create function attendx.queue_push() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.push_devices where student_id=new.student_id) then
  insert into public.push_outbox(notification_id) values(new.id);
 end if;
 return new;
end $$;
create trigger queue_notification after insert on public.notifications for each row execute function attendx.queue_push();
commit;

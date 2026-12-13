begin;

create table public.enrollment_branch_codes (
 id uuid primary key default gen_random_uuid(),
 prefix text not null default '' check(prefix ~ '^[A-Z0-9]{0,39}$'),
 digit_position int not null check(digit_position between 1 and 40),
 digit text not null check(digit ~ '^[0-9]$'),
 branch_id uuid not null references public.branches,
 unique(prefix,digit_position,digit)
);
create table public.enrollment_placements (
 id uuid primary key default gen_random_uuid(),
 first_id text not null check(first_id ~ '^[A-Z0-9][A-Z0-9/_-]{1,39}$'),
 last_id text not null,
 branch_id uuid not null references public.branches,
 lab_group_id uuid not null references public.lab_groups,
 priority int not null default 0 check(priority between -1000 and 1000),
 check(first_id=last_id or (
   first_id ~ '^[0-9]+$' and last_id ~ '^[0-9]+$' and
   length(first_id)=length(last_id) and first_id collate "C" <= last_id collate "C"
 )),
 unique(first_id,last_id,priority)
);
create index placement_scope on public.enrollment_placements(branch_id,lab_group_id);
create table public.subject_lab_groups (
 subject_id uuid references public.subjects,lab_group_id uuid references public.lab_groups,
 primary key(subject_id,lab_group_id)
);
create table public.subject_links (
 lecture_id uuid references public.subjects,part_id uuid references public.subjects,
 primary key(lecture_id,part_id), check(lecture_id<>part_id)
);
alter table public.subjects add column teaching_kind public.session_kind not null default 'lecture';
update public.subjects set teaching_kind='lab' where is_lab;

create table public.weekly_slots (
 id uuid primary key default gen_random_uuid(),
 starts_on date not null, payload jsonb not null check(jsonb_typeof(payload)='object'),
 active boolean not null default true, last_error text, updated_at timestamptz not null default now()
);
alter table public.class_sessions add column weekly_slot_id uuid references public.weekly_slots;
alter table public.class_sessions add column weekly_override boolean not null default false;
create unique index weekly_session_dates on public.class_sessions(weekly_slot_id,local_date) where weekly_slot_id is not null;
create table attendx.weekly_skips (
 slot_id uuid references public.weekly_slots, day date not null, primary key(slot_id,day)
);
create table public.weekly_holidays (
 weekday int primary key check(weekday between 1 and 7),
 starts_on date not null
);
alter table public.college_events add column weekly boolean not null default false;
create unique index weekly_holiday_dates on public.college_events(event_date) where weekly;

create table public.student_support_requests (
 id uuid primary key default gen_random_uuid(), student_id uuid not null references public.profiles,
 kind text not null check(kind in ('password','placement')),
 requested_branch uuid references public.branches,
 requested_group uuid references public.lab_groups,
 status text not null default 'pending' check(status in ('pending','resolved','declined')),
 created_at timestamptz not null default now(), resolved_at timestamptz,
 check((kind='placement')=(requested_branch is not null and requested_group is not null))
);
create unique index pending_support on public.student_support_requests(student_id,kind) where status='pending';
create index support_inbox on public.student_support_requests(status,created_at desc);

do $$
declare item text;
begin
 foreach item in array array['enrollment_branch_codes','enrollment_placements','subject_lab_groups','subject_links',
   'weekly_slots','weekly_holidays','student_support_requests'] loop
  execute format('alter table public.%I enable row level security',item);
  execute format('revoke all on public.%I from public,anon,authenticated',item);
  execute format('grant select on public.%I to authenticated',item);
  execute format('create policy admin_read on public.%I for select to authenticated using ((select public.is_admin()))',item);
  execute format('create trigger audit_row after insert or update or delete on public.%I for each row execute function attendx.audit()',item);
 end loop;
end $$;
create policy student_own_support on public.student_support_requests for select to authenticated
 using (student_id=(select auth.uid()));
revoke all on attendx.weekly_skips from public,anon,authenticated;

create or replace function public.suggest_enrollment(college_id text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare enrollment_id text:=upper(trim(college_id)); branch_key uuid; group_key uuid;
 branch_name text; group_name text;
begin
 if enrollment_id is null or enrollment_id !~ '^[A-Z0-9][A-Z0-9/_-]{1,39}$' then return '{}'::jsonb; end if;
 select r.branch_id,r.lab_group_id,b.name,g.name into branch_key,group_key,branch_name,group_name
 from public.enrollment_placements r join public.branches b on b.id=r.branch_id and b.active
 join public.lab_groups g on g.id=r.lab_group_id and g.active
 where length(r.first_id)=length(enrollment_id) and (
   enrollment_id=r.first_id or (r.first_id<>r.last_id and enrollment_id ~ '^[0-9]+$'
    and (enrollment_id collate "C") >= (r.first_id collate "C") and (enrollment_id collate "C") <= (r.last_id collate "C"))
 )
 order by (r.first_id=r.last_id) desc,r.priority desc,
 case when r.first_id<>r.last_id then r.last_id::numeric-r.first_id::numeric else 0 end, r.id limit 1;
 if branch_key is null then
  select b.id,b.name into branch_key,branch_name
  from public.enrollment_branch_codes c join public.branches b on b.id=c.branch_id and b.active
  where starts_with(enrollment_id,c.prefix) and substr(enrollment_id,c.digit_position,1)=c.digit
  order by length(c.prefix) desc,c.digit_position,c.id limit 1;
  -- A branch with exactly one active mapping can suggest that group as well.
  select t.id,t.name into group_key,group_name from (
   select g.id,g.name,count(*) over() as matches
   from public.branch_lab_groups m join public.lab_groups g on g.id=m.lab_group_id and g.active
   where m.branch_id=branch_key
  ) t where t.matches=1;
 end if;
 return jsonb_build_object('branch_id',branch_key,'branch',branch_name,'lab_group_id',group_key,'lab_group',group_name);
end $$;

create function public.admin_enrollment_rule(rule_type text,data jsonb) returns uuid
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
  insert into public.enrollment_placements(id,first_id,last_id,branch_id,lab_group_id,priority)
  values(rule_id,first_number,last_number,branch_key,group_key,coalesce(nullif(data->>'priority','')::int,0))
  on conflict(id) do update set first_id=excluded.first_id,last_id=excluded.last_id,branch_id=excluded.branch_id,
   lab_group_id=excluded.lab_group_id,priority=excluded.priority;
 end if;
 return rule_id;
end $$;

create function public.admin_remove_scope(resource text, item_key uuid) returns text
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if resource not in ('branches','lab_groups') or resource is null then raise exception 'Choose a branch or lab group'; end if;
 if exists(select 1 from public.weekly_slots w
   where w.payload->(case resource when 'branches' then 'branches' else 'lab_groups' end) ? item_key::text)
 then
  if resource='branches' then update public.branches set active=false where id=item_key;
  else update public.lab_groups set active=false where id=item_key; end if;
  return 'archived';
 end if;
 begin
  if resource='branches' then
   delete from public.branches where id=item_key;
  else
   delete from public.lab_groups where id=item_key;
  end if;
  if not found then raise exception 'Record not found'; end if;
  return 'deleted';
 exception when foreign_key_violation then
  if resource='branches' then update public.branches set active=false where id=item_key;
  else update public.lab_groups set active=false where id=item_key; end if;
  return 'archived';
 end;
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

create function attendx.save_class(data jsonb, alert_students boolean) returns uuid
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
 if alert_students then
 insert into public.notifications(student_id,category,title,body)
 select id,'timetable',case when existing.id is null then 'New class scheduled' else 'Class timetable changed' end,
 (select name from public.subjects where id=subject_key)||' · '||day::text
 from (select student_id as id from public.session_roster where session_id=session_key union select unnest(prior_audience)) audience;
 end if;
 return session_key;
end $$;

create or replace function public.admin_save_session(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare saved uuid; previous public.class_sessions;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into previous from public.class_sessions where id=(data->>'id')::uuid;
 saved:=attendx.save_class(data,true);
 if previous.weekly_slot_id is not null then
  if previous.local_date is distinct from (data->>'local_date')::date then
   insert into attendx.weekly_skips(slot_id,day) values(previous.weekly_slot_id,previous.local_date) on conflict do nothing;
  end if;
  update public.class_sessions set weekly_override=true where id=saved and not weekly_override;
 end if;
 return saved;
end $$;

create function attendx.remove_future_class(session_key uuid, alert_students boolean) returns void
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions;
begin
 select * into item from public.class_sessions where id=session_key for update;
 if not found then raise exception 'Session not found'; end if;
 if item.state<>'scheduled' or item.opens_at<=clock_timestamp()
 or exists(select 1 from public.attendance where session_id=session_key)
 or exists(select 1 from public.session_cancellation_branches where session_id=session_key)
 or exists(select 1 from public.session_cancellation_groups where session_id=session_key)
 then raise exception 'Only unchanged future sessions can be deleted. Use cancellation to preserve the history.'; end if;
 if alert_students then
  insert into public.notifications(student_id,category,title,body)
  select student_id,'timetable','Class removed from timetable',
   (select name from public.subjects where id=item.subject_id)||' · '||item.local_date::text
  from public.session_roster where session_id=session_key;
 end if;
 delete from public.session_roster where session_id=session_key;
 delete from public.session_branches where session_id=session_key;
 delete from public.session_lab_groups where session_id=session_key;
 delete from public.class_sessions where id=session_key;
end $$;

create or replace function public.admin_remove_session(session_key uuid) returns text
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 insert into attendx.weekly_skips(slot_id,day)
 select weekly_slot_id,local_date from public.class_sessions where id=session_key and weekly_slot_id is not null on conflict do nothing;
 perform attendx.remove_future_class(session_key,true);
 return 'deleted';
end $$;

create or replace function public.admin_remove_subject(subject_key uuid) returns text
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from public.subjects where id=subject_key) then raise exception 'Subject not found'; end if;
 if exists(select 1 from public.class_sessions where subject_id=subject_key)
 or exists(select 1 from public.lab_components where subject_id=subject_key)
 or exists(select 1 from public.weekly_slots where payload->>'subject_id'=subject_key::text) then
  update public.subjects set active=false where id=subject_key;
  return 'archived';
 end if;
 delete from public.subject_branches where subject_id=subject_key;
 delete from public.subject_lab_groups where subject_id=subject_key;
 delete from public.subject_links where lecture_id=subject_key or part_id=subject_key;
 delete from public.subjects where id=subject_key;
 return 'deleted';
end $$;

create function attendx.college_day() returns date language sql stable set search_path='' as $$
 select (now() at time zone timezone)::date from public.app_settings
$$;
create function attendx.materialize_holidays() returns void
language sql security definer set search_path='' as $$
 insert into public.college_events(title,event_date,description,college_wide,weekly)
 select 'Weekly college holiday',dates.day,'College-wide recurring holiday',true,true
 from (select attendx.college_day()+n as day from generate_series(0,42) n) dates
 join public.weekly_holidays h on h.weekday=extract(isodow from dates.day) and dates.day>=h.starts_on
 on conflict(event_date) where weekly do update set active=true where not public.college_events.active
$$;

create function attendx.fill_weekly_slot(slot_key uuid,strict_errors boolean default true) returns void
language plpgsql security definer set search_path='' as $$
declare slot public.weekly_slots; instance_day date; instance uuid; issue text; now_day date:=attendx.college_day(); cfg public.app_settings;
begin
 select * into slot from public.weekly_slots where id=slot_key and active;
 if not found then return; end if;
 select * into cfg from public.app_settings;
 for instance_day in
  select now_day+n from generate_series(0,42) n
  where (now_day+n)>=slot.starts_on and extract(isodow from now_day+n)=extract(isodow from slot.starts_on)
 loop
  if ((instance_day+(slot.payload->>'start_time')::time) at time zone cfg.timezone)-make_interval(mins=>cfg.mark_before)<=now()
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

create function attendx.maintain_weekly_schedule() returns int
language plpgsql security definer set search_path='' as $$
declare slot_key uuid; processed int:=0;
begin
 if not pg_try_advisory_xact_lock(874623,1) then return 0; end if;
 perform attendx.materialize_holidays();
 for slot_key in select id from public.weekly_slots where active order by updated_at,id loop
  begin
   perform attendx.fill_weekly_slot(slot_key,false);
   processed:=processed+1;
  exception when others then
   update public.weekly_slots set last_error=left(sqlerrm,300) where id=slot_key and last_error is distinct from left(sqlerrm,300);
  end;
 end loop;
 return processed;
end $$;

create function public.admin_refresh_weekly() returns int
language plpgsql security definer set search_path='' as $$
begin perform attendx.require_admin(); return attendx.maintain_weekly_schedule(); end $$;

create function public.admin_weekly_slot(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare slot_key uuid:=coalesce(nullif(data->>'id','')::uuid,gen_random_uuid());
 first_day date:=nullif(data->>'starts_on','')::date; item uuid;
 payload jsonb:=data-'id'-'starts_on'-'active'-'local_date'; enabled boolean:=coalesce((data->>'active')::boolean,true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if enabled and (first_day is null or first_day>attendx.college_day()+35 or payload->>'subject_id' is null)
  then raise exception 'Choose a subject and a first date in the next five weeks'; end if;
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

create function public.admin_weekly_holidays(days int[]) returns void
language plpgsql security definer set search_path='' as $$
declare today date:=attendx.college_day();
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if days is null or exists(select 1 from unnest(days) x(day) where day is null or day not between 1 and 7)
 then raise exception 'Select valid weekdays'; end if;
 delete from public.weekly_holidays where not(weekday=any(days));
 insert into public.weekly_holidays(weekday,starts_on)
 select distinct day,today+1 from unnest(days) x(day) on conflict do nothing;
 update public.college_events e set active=false where e.weekly and e.active and e.event_date>today
 and not exists(select 1 from public.weekly_holidays h where h.weekday=extract(isodow from e.event_date) and h.starts_on<=e.event_date);
 perform attendx.materialize_holidays();
 update public.session_roster r set exclusion=attendx.exclusion_for(c.id,c.local_date,r.branch_id,r.lab_group_id)
 from public.class_sessions c where c.id=r.session_id and c.state='scheduled' and c.local_date>today and c.opens_at>now()
 and r.exclusion is distinct from attendx.exclusion_for(c.id,c.local_date,r.branch_id,r.lab_group_id);
end $$;

create function attendx.combined_subjects(from_day date,to_day date) returns jsonb
language sql stable set search_path='' as $$
 with linked as (
  select lecture_id as bundle_id,part_id as subject_id from public.subject_links
  union select lecture_id,lecture_id from public.subject_links
 ), totals as (
  select l.bundle_id,count(*) filter(where h.counted) total,
   count(*) filter(where h.counted and h.attendance_status='present') attended,
   count(*) filter(where h.counted and h.attendance_status='absent') missed
  from linked l join public.attendance_history h on h.subject_id=l.subject_id
  where h.student_id=auth.uid()
  and (from_day is null or h.local_date>=from_day) and (to_day is null or h.local_date<=to_day)
  group by l.bundle_id
 )
 select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object('name',s.name,'code',s.code,
   'parts',(select string_agg(p.name,', ' order by p.name) from linked l join public.subjects p on p.id=l.subject_id where l.bundle_id=t.bundle_id))
   order by s.name),'[]'::jsonb) from totals t join public.subjects s on s.id=t.bundle_id
$$;
create or replace function public.student_summary(from_day date default null,to_day date default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 return public.my_summary(from_day,to_day)||jsonb_build_object('bundles',attendx.combined_subjects(from_day,to_day));
end $$;

create function attendx.notify_support(student_key uuid, title_text text) returns void
language sql security definer set search_path='' as $$
 insert into public.notifications(student_id,category,title,body)
 select a.id,'student_support',title_text,s.full_name||' · '||s.enrollment
 from public.profiles a cross join public.profiles s
 where a.role='super_admin' and a.status='approved' and s.id=student_key
$$;

create function public.request_student_password_reset(college_id text) returns void
language plpgsql security definer set search_path='' as $$
declare student_key uuid;
begin
 select id into student_key from public.profiles where enrollment=upper(trim(college_id)) and role='student' and status='approved';
 if not found then return; end if;
 insert into public.student_support_requests(student_id,kind) values(student_key,'password') on conflict do nothing;
 if found then perform attendx.notify_support(student_key,'Student password reset requested'); end if;
end $$;

create or replace function public.student_auth_identity(college_id text)
returns text language sql stable security definer set search_path='' as $$
 select u.email from public.profiles p join auth.users u on u.id=p.id
 where p.enrollment=upper(trim(college_id)) and p.role='student' and p.status='approved'
 and (coalesce(u.raw_app_meta_data->>'attendx_temporary_password','false')<>'true'
  or case when (u.raw_app_meta_data->>'attendx_temporary_expires') ~ '^[0-9]{1,12}$'
       then (u.raw_app_meta_data->>'attendx_temporary_expires')::bigint > extract(epoch from now()) else false end)
$$;
create or replace function attendx.is_approved_student() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles p join auth.users u on u.id=p.id
 where p.id=auth.uid() and p.role='student' and p.status='approved'
 and coalesce(u.raw_app_meta_data->>'attendx_temporary_password','false')<>'true')
$$;
create function public.current_student_password_target() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',p.id,'email',u.email,'temporary',coalesce(u.raw_app_meta_data->>'attendx_temporary_password','false')='true')
 from public.profiles p join auth.users u on u.id=p.id
 where p.id=auth.uid() and p.role='student' and p.status='approved'
 and (coalesce(u.raw_app_meta_data->>'attendx_temporary_password','false')<>'true'
  or case when (u.raw_app_meta_data->>'attendx_temporary_expires') ~ '^[0-9]{1,12}$'
       then (u.raw_app_meta_data->>'attendx_temporary_expires')::bigint > extract(epoch from now()) else false end)
$$;
create or replace function public.admin_begin_student_password_reset(student_key uuid) returns uuid
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 if not exists(select 1 from public.profiles where id=student_key and role='student' and status='approved')
 then raise exception 'An approved student account is required'; end if;
 insert into public.admin_audit_logs(actor,action,entity,record_key)
 values(auth.uid(),'password_reset_requested','profiles',student_key::text);
 return student_key;
end $$;
create function public.admin_complete_password_reset(student_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 update public.student_support_requests set status='resolved',resolved_at=now()
 where student_id=student_key and kind='password' and status='pending';
end $$;

create function public.student_request_placement(branch_key uuid,group_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if not attendx.scope_valid(array[branch_key],array[group_key]) then raise exception 'Choose an active branch and lab group'; end if;
 if exists(select 1 from public.profiles p where p.id=auth.uid() and p.branch_id=branch_key and p.lab_group_id=group_key)
 then raise exception 'Your profile already has this placement'; end if;
 insert into public.student_support_requests(student_id,kind,requested_branch,requested_group)
 values(auth.uid(),'placement',branch_key,group_key)
 on conflict(student_id,kind) where status='pending' do update
 set requested_branch=excluded.requested_branch,requested_group=excluded.requested_group
 where public.student_support_requests.requested_branch<>excluded.requested_branch
 or public.student_support_requests.requested_group<>excluded.requested_group;
 if found then perform attendx.notify_support(auth.uid(),'Branch or lab group change requested'); end if;
end $$;
create function public.admin_review_support(request_key uuid,accepted boolean) returns void
language plpgsql security definer set search_path='' as $$
declare item public.student_support_requests;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.student_support_requests r where r.id=request_key and r.status='pending' for update;
 if not found then raise exception 'This request has already been reviewed'; end if;
 if accepted is null or (accepted and item.kind='password') then raise exception 'Use the temporary password action'; end if;
 if accepted then perform public.admin_assign_student(item.student_id,item.requested_branch,item.requested_group); end if;
 update public.student_support_requests set status=case when accepted then 'resolved' else 'declined' end,resolved_at=now() where id=request_key;
end $$;

create or replace function public.admin_approval_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return jsonb_build_object(
  'pending',(select count(*) from public.registration_requests where status='pending'),
  'support',(select count(*) from public.student_support_requests where status='pending'),
  'recent',coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
   select p.full_name,p.enrollment,r.created_at,b.name branch,g.name lab_group
   from public.registration_requests r join public.profiles p on p.id=r.student_id
   join public.branches b on b.id=p.branch_id join public.lab_groups g on g.id=p.lab_group_id
   where r.status='pending' order by r.created_at desc limit 6
  ) q),'[]'::jsonb));
end $$;
create or replace function public.student_overview(today date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 return jsonb_build_object(
 'summary', public.student_summary(),
 'history', coalesce((select jsonb_agg(to_jsonb(h) order by h.starts_at,h.session_id) from public.student_history(today,today+30) h),'[]'::jsonb),
 'recent', coalesce((select jsonb_agg(to_jsonb(h) order by h.starts_at,h.session_id) from public.student_history(today-21,today) h),'[]'::jsonb),
 'events', coalesce((select jsonb_agg(to_jsonb(e) order by e.event_date) from (
  select e.* from public.college_events e where e.event_date>=today and attendx.has_event(e.id)
  order by e.event_date limit 10
 ) e),'[]'::jsonb),
 'announcements', coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
  select a.* from public.announcements a where attendx.has_announcement(a.id) order by a.created_at desc limit 3
 ) a),'[]'::jsonb),
 'notifications', coalesce((select jsonb_agg(to_jsonb(n) order by n.created_at desc) from (
  select n.* from public.notifications n where n.student_id=auth.uid() order by n.created_at desc limit 3
 ) n),'[]'::jsonb),
 'unread', (select count(*) from public.notifications n where n.student_id=auth.uid() and n.read_at is null)
 );
end $$;

create or replace function public.mark_attendance(session_key uuid) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare student_key uuid:=auth.uid(); item public.class_sessions; stamp timestamptz;
begin
 perform pg_advisory_xact_lock_shared(874623,1);
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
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

create or replace function public.admin_decide(student_key uuid, decision public.approval_state, explanation text default null)
returns void language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if decision is null or decision='pending' or (decision='rejected' and coalesce(length(trim(explanation)),0)<3)
 or coalesce(length(explanation),0)>500 then raise exception 'Choose a decision and include a rejection reason'; end if;
 if exists(select 1 from public.profiles where id=student_key and role='student' and status=decision) then return; end if;
 update public.profiles set status=decision,updated_at=now() where id=student_key and role='student';
 if not found then raise exception 'Student not found'; end if;
 update public.registration_requests set status=decision,decided_at=now(),decided_by=auth.uid(),reason=explanation
 where student_id=student_key;
 if decision='approved' then
  update auth.users set banned_until=null,email_confirmed_at=coalesce(email_confirmed_at,now()),updated_at=now() where id=student_key;
  perform attendx.refresh_student(student_key);
 else
  update auth.users set banned_until='2099-01-01 00:00:00+00',updated_at=now() where id=student_key;
  delete from public.session_roster r using public.class_sessions s where r.student_id=student_key
   and r.session_id=s.id and s.state='scheduled' and s.opens_at>now();
 end if;
 insert into public.notifications(student_id,category,title,body)
 values(student_key,'registration','Registration '||decision::text,coalesce(explanation,'Your registration has been reviewed.'));
end $$;


revoke all on function attendx.save_class(jsonb,boolean),attendx.remove_future_class(uuid,boolean),
 attendx.college_day(),attendx.materialize_holidays(),attendx.fill_weekly_slot(uuid,boolean),
 attendx.maintain_weekly_schedule(),attendx.combined_subjects(date,date),attendx.notify_support(uuid,text)
 from public,anon,authenticated;
revoke all on function public.suggest_enrollment(text),public.admin_enrollment_rule(text,jsonb),
 public.admin_remove_scope(text,uuid),public.admin_refresh_weekly(),public.admin_weekly_slot(jsonb),
 public.admin_weekly_holidays(int[]),public.request_student_password_reset(text),public.current_student_password_target(),
 public.admin_complete_password_reset(uuid),public.student_request_placement(uuid,uuid),public.admin_review_support(uuid,boolean)
 from public,anon,authenticated;
grant execute on function public.suggest_enrollment(text) to anon,authenticated;
grant execute on function public.request_student_password_reset(text) to service_role;
grant execute on function public.admin_enrollment_rule(text,jsonb),public.admin_remove_scope(text,uuid),
 public.admin_refresh_weekly(),public.admin_weekly_slot(jsonb),public.admin_weekly_holidays(int[]),
 public.current_student_password_target(),public.admin_complete_password_reset(uuid),
 public.student_request_placement(uuid,uuid),public.admin_review_support(uuid,boolean) to authenticated;
notify pgrst,'reload schema';
commit;

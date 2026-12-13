begin;
-- Private rollback journal. No client can write or read its payload directly.
create table if not exists attendx.week_changes(
 id uuid primary key default gen_random_uuid(), term_id uuid not null,
 effective date not null, actor uuid not null, published timestamptz not null default clock_timestamp(),
 previous jsonb not null, created uuid[] not null, expected jsonb not null,
 undone timestamptz, undone_by uuid
);
alter table attendx.week_changes enable row level security;
revoke all on attendx.week_changes from public,anon,authenticated;
create index if not exists changes_by_term on attendx.week_changes(term_id,published desc);

create or replace function attendx.week_snapshot(term uuid) returns jsonb
language sql stable security definer set search_path='' as $$
 select to_jsonb(encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(w)-'last_error' order by id),'[]')::text,'UTF8')),'hex'))
 from public.weekly_slots w where semester_id=term
$$;

-- Refuse to discard dated exceptions, manual cancellations or attendance.
create or replace function attendx.cut_plan(k uuid, boundary date) returns void
language plpgsql security definer set search_path='' as $$
declare i uuid;
begin
 if exists(select from attendx.weekly_skips where slot_id=k and day>=boundary)
 or exists(select from public.class_sessions c where c.weekly_slot_id=k and c.local_date>=boundary
 and (c.weekly_override or c.state<>'scheduled' or c.opens_at<=now() or c.attendance_credit_at is not null))
 then raise exception 'This plan has a dated exception or protected class. Leave that plan unchanged and review its dated classes.'; end if;
 for i in select id from public.class_sessions where weekly_slot_id=k and local_date>=boundary
 loop perform attendx.remove_future_class(i,false); end loop;
end $$;

create or replace function attendx.check_plan(k uuid, boundary date) returns void
language plpgsql security definer set search_path='' as $$
declare w public.weekly_slots; p jsonb; lastday date; firstday date; d date; b uuid[]; g uuid[];
begin
 select * into strict w from public.weekly_slots where id=k;
 p:=w.payload;
 select least(t.ends_on,w.ends_on) into lastday from public.semesters t where id=w.semester_id;
 firstday:=greatest(boundary,w.starts_on);
 firstday:=firstday+((7+(w.starts_on-firstday)%7)%7);
 if firstday>lastday then return; end if;
 -- Reuse the normal class validator even outside the 42-day generation window.
 -- Roll back this trial insert, including its roster, before generating real dates.
 begin
  perform attendx.save_class((p-'id')||jsonb_build_object('local_date',firstday)
   ||case when attendx.exam_attendance_paused(firstday,false)
    then '{"overlap_reason":"Exam day skipped in weekly generation"}'::jsonb else '{}'::jsonb end,false);
  raise sqlstate 'AX001';
 exception when sqlstate 'AX001' then null; end;
 b:=attendx.strings(p,'branches'); g:=attendx.strings(p,'lab_groups');
 if coalesce(length(trim(p->>'overlap_reason')),0)<5 then
  if exists(select from public.weekly_slots x where x.id<>k and x.active and x.semester_id=w.semester_id
    and (x.starts_on-firstday)%7=0
    and greatest(firstday,x.starts_on)<=least(lastday,x.ends_on)
    and (p->>'start_time')::time<(x.payload->>'end_time')::time
    and (x.payload->>'start_time')::time<(p->>'end_time')::time
    and b && attendx.strings(x.payload,'branches')
    and (cardinality(g)=0 or cardinality(attendx.strings(x.payload,'lab_groups'))=0
         or g && attendx.strings(x.payload,'lab_groups')))
  then raise exception 'Weekly classes overlap. Check the time, branches and lab groups.'; end if;
  for d in select c.local_date from public.class_sessions c cross join public.app_settings cfg
   where c.state='scheduled' and c.weekly_slot_id is distinct from k
   and c.local_date between firstday and lastday and (c.local_date-firstday)%7=0
   and c.starts_at < ((c.local_date+(p->>'end_time')::time) at time zone cfg.timezone)
   and c.ends_at > ((c.local_date+(p->>'start_time')::time) at time zone cfg.timezone)
   and not attendx.exam_attendance_paused(c.local_date,false)
   and exists(select from public.session_branches sb where sb.session_id=c.id and sb.branch_id=any(b))
   and (cardinality(g)=0 or not exists(select from public.session_lab_groups sg where sg.session_id=c.id)
     or exists(select from public.session_lab_groups sg where sg.session_id=c.id and sg.lab_group_id=any(g)))
   limit 1
  loop raise exception 'A scheduled class overlaps on %. Check that date.',d; end loop;
 end if;
 perform attendx.fill_weekly_slot(k);
end $$;

create or replace function public.admin_week_change_status(term uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare j attendx.week_changes;
begin
 perform attendx.require_admin();
 select * into j from attendx.week_changes where term_id=term and undone is null order by published desc limit 1;
 if not found or j.effective<=attendx.college_day() or j.expected<>attendx.week_snapshot(term)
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
 values(term,boundary,auth.uid(),oldplans,added,attendx.week_snapshot(term)) returning id into changeid;
 return changeid;
end $$;

create or replace function public.admin_undo_week(term uuid, change_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare j attendx.week_changes; k uuid; w public.weekly_slots;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 perform 1 from public.semesters where id=term and closed_at is null for update;
 if not found or (public.admin_week_change_status(term)->>'id')::uuid is distinct from change_id or change_id is null
 then raise exception 'Undo is unavailable. The week started or the timetable has changed.'; end if;
 select * into strict j from attendx.week_changes where id=change_id;
 foreach k in array j.created loop
  perform attendx.cut_plan(k,j.effective);
  delete from public.weekly_slots where id=k;
 end loop;
 for w in select * from jsonb_populate_recordset(null::public.weekly_slots,j.previous) loop
  update public.weekly_slots set ends_on=w.ends_on,active=w.active,updated_at=w.updated_at where id=w.id;
 end loop;
 for w in select * from jsonb_populate_recordset(null::public.weekly_slots,j.previous) loop
  perform attendx.check_plan(w.id,j.effective);
 end loop;
 update attendx.week_changes set undone=clock_timestamp(),undone_by=auth.uid() where id=j.id;
end $$;
revoke all on function attendx.week_snapshot(uuid),attendx.cut_plan(uuid,date),attendx.check_plan(uuid,date),
 public.admin_week_change_status(uuid),public.admin_change_week(uuid,date,jsonb),public.admin_undo_week(uuid,uuid)
 from public,anon,authenticated;
grant execute on function public.admin_week_change_status(uuid),public.admin_change_week(uuid,date,jsonb),public.admin_undo_week(uuid,uuid) to authenticated;
commit;

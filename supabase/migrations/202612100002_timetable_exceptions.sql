begin;

create table attendx.weekly_holiday_exceptions (day date primary key);
revoke all on attendx.weekly_holiday_exceptions from public,anon,authenticated;

create or replace function attendx.materialize_holidays() returns void
language sql security definer set search_path='' as $$
 insert into public.college_events(title,event_date,description,college_wide,weekly)
 select 'Weekly college holiday',dates.day,'College-wide recurring holiday',true,true
 from (select attendx.college_day()+n as day from generate_series(0,42) n) dates
 join public.weekly_holidays h on h.weekday=extract(isodow from dates.day) and dates.day>=h.starts_on
 where not exists(select 1 from attendx.weekly_holiday_exceptions x where x.day=dates.day)
 on conflict(event_date) where weekly do update set active=true where not public.college_events.active
$$;

create function attendx.refresh_holiday_rosters(target_day date default null) returns void
language sql security definer set search_path='' as $$
 update public.session_roster r set exclusion=attendx.exclusion_for(s.id,s.local_date,r.branch_id,r.lab_group_id)
 from public.class_sessions s where r.session_id=s.id and s.state='scheduled'
 and s.local_date>=attendx.college_day() and (target_day is null or s.local_date=target_day)
 and not exists(select 1 from public.attendance a where a.session_id=r.session_id and a.student_id=r.student_id)
 and r.exclusion is distinct from attendx.exclusion_for(s.id,s.local_date,r.branch_id,r.lab_group_id)
$$;
revoke all on function attendx.refresh_holiday_rosters(date) from public,anon,authenticated;

create function public.admin_set_holiday_exception(target_day date, working_day boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if target_day is null or working_day is null or target_day<attendx.college_day()
 then raise exception 'Choose today or a future date'; end if;
 if working_day then
  insert into attendx.weekly_holiday_exceptions(day) values(target_day) on conflict do nothing;
  update public.college_events e set active=false where e.event_date=target_day and e.weekly and e.active;
 else
  delete from attendx.weekly_holiday_exceptions where day=target_day;
  perform attendx.materialize_holidays();
 end if;
 perform attendx.refresh_holiday_rosters(target_day);
 insert into public.admin_audit_logs(actor,action,entity,record_key,after_data)
 values(auth.uid(),'weekly_holiday_exception','college_events',target_day::text,jsonb_build_object('working_day',working_day));
end $$;

create function public.admin_copy_weekday(source_weekday int, target_day date) returns int
language plpgsql security definer set search_path='' as $$
declare entry record; cfg public.app_settings; created int:=0; planned_groups uuid[];
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if source_weekday is null or source_weekday not between 1 and 7 or target_day is null
 or target_day<=attendx.college_day() then raise exception 'Choose a source weekday and a future date'; end if;
 select * into cfg from public.app_settings;
 if exists(select 1 from public.college_events e where e.event_date=target_day and e.active and e.college_wide)
 then raise exception 'Make this date a working day before copying classes'; end if;
 if not exists(select 1 from public.weekly_slots w where w.active and extract(isodow from w.starts_on)=source_weekday)
 then raise exception 'There are no active weekly classes on the selected weekday'; end if;
 for entry in select w.payload from public.weekly_slots w where w.active and extract(isodow from w.starts_on)=source_weekday
 order by w.payload->>'start_time',w.id loop
  planned_groups:=attendx.strings(entry.payload,'lab_groups');
  if cardinality(planned_groups)=0 then
   select coalesce(array_agg(g.lab_group_id),'{}'::uuid[]) into planned_groups
    from public.subject_lab_groups g where g.subject_id=(entry.payload->>'subject_id')::uuid;
  end if;
  if not exists(select 1 from public.class_sessions s where s.local_date=target_day and s.state<>'cancelled'
   and s.subject_id=(entry.payload->>'subject_id')::uuid and s.component_id is not distinct from (entry.payload->>'component_id')::uuid
   and s.kind::text=entry.payload->>'kind'
   and s.starts_at=((target_day+(entry.payload->>'start_time')::time) at time zone cfg.timezone)
   and s.ends_at=((target_day+(entry.payload->>'end_time')::time) at time zone cfg.timezone)
   and s.location=trim(entry.payload->>'location')
   and s.teacher=coalesce(trim(entry.payload->>'teacher'),'')
   and array(select b.branch_id from public.session_branches b where b.session_id=s.id) <@ attendx.strings(entry.payload,'branches')
   and array(select b.branch_id from public.session_branches b where b.session_id=s.id) @> attendx.strings(entry.payload,'branches')
   and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=s.id) <@ planned_groups
   and array(select g.lab_group_id from public.session_lab_groups g where g.session_id=s.id) @> planned_groups
  ) then
   perform attendx.save_class((entry.payload-'id'-'overlap_reason')||jsonb_build_object('local_date',target_day),false);
   created:=created+1;
  end if;
 end loop;
 return created;
end $$;

revoke all on function public.admin_set_holiday_exception(date,boolean),public.admin_copy_weekday(int,date) from public,anon,authenticated;
grant execute on function public.admin_set_holiday_exception(date,boolean),public.admin_copy_weekday(int,date) to authenticated;
notify pgrst, 'reload schema';
commit;

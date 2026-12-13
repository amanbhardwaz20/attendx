begin;

alter table attendx.section_resets add column saved_backup jsonb;

create function public.admin_recovery_status() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return coalesce((select jsonb_object_agg(section,jsonb_build_object(
  'saved_at',reset_at,'has_saved_backup',saved_backup is not null
 )) from attendx.section_resets),'{}'::jsonb);
end $$;

create function public.admin_backup_and_reset(section_key text) returns void
language plpgsql security definer set search_path='' as $$
declare backup jsonb;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 backup:=public.admin_export_section(section_key);
 perform public.admin_reset_section(backup,'RESET '||upper(section_key));
 update attendx.section_resets set saved_backup=backup where section=section_key;
end $$;

create function public.admin_saved_backup(section_key text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare backup jsonb;
begin
 perform attendx.require_admin();
 select saved_backup into backup from attendx.section_resets where section=section_key;
 if backup is null then raise exception 'No backup is saved for this section'; end if;
 return backup;
end $$;

create function public.admin_restore_saved_section(section_key text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 perform public.admin_restore_section(public.admin_saved_backup(section_key));
end $$;

alter table public.class_sessions add column removed_at timestamptz;

create function public.admin_archive_session(session_key uuid) returns void
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found or item.state<>'scheduled' or item.opens_at<=clock_timestamp()
  or exists(select 1 from public.attendance where session_id=session_key)
  or exists(select 1 from public.session_cancellation_branches where session_id=session_key)
  or exists(select 1 from public.session_cancellation_groups where session_id=session_key)
 then raise exception 'Only an unchanged upcoming class can be removed. Use cancellation for other classes'; end if;
 update public.class_sessions set state='cancelled',removed_at=now() where id=session_key;
end $$;

create function public.admin_restore_session(session_key uuid) returns void
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions; branches uuid[]; groups uuid[];
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found or item.state='conducted' then raise exception 'Choose a class with a cancellation or removal'; end if;
 if item.state='scheduled'
  and not exists(select 1 from public.session_cancellation_branches where session_id=session_key)
  and not exists(select 1 from public.session_cancellation_groups where session_id=session_key)
 then raise exception 'This class has no cancellation to restore'; end if;
 select coalesce(array_agg(branch_id),'{}') into branches from public.session_branches where session_id=session_key;
 select coalesce(array_agg(lab_group_id),'{}') into groups from public.session_lab_groups where session_id=session_key;
 if attendx.overlaps(item.id,item.starts_at,item.ends_at,branches,groups)
 then raise exception 'Restoring this class conflicts with another scheduled class'; end if;
 if item.state='cancelled' then
  update public.class_sessions set state='scheduled',removed_at=null,cancellation_reason=null,
   weekly_override=weekly_override or removed_at is not null
  where id=session_key;
 else
  delete from public.session_cancellation_branches where session_id=session_key;
  delete from public.session_cancellation_groups where session_id=session_key;
 end if;
 update public.session_roster r set exclusion=attendx.exclusion_for(item.id,item.local_date,r.branch_id,r.lab_group_id)
 where r.session_id=item.id;
 if item.local_date>=attendx.college_day() then
  insert into public.session_roster(session_id,student_id,branch_id,lab_group_id,exclusion)
  select item.id,p.id,p.branch_id,p.lab_group_id,
   attendx.exclusion_for(item.id,item.local_date,p.branch_id,p.lab_group_id)
  from public.profiles p join auth.users u on u.id=p.id
  where p.role='student' and p.status='approved' and u.email_confirmed_at is not null
   and p.branch_id=any(branches) and (cardinality(groups)=0 or p.lab_group_id=any(groups))
  on conflict do nothing;
 end if;
 insert into public.admin_audit_logs(actor,action,entity,record_key)
 values(auth.uid(),'restore_session','class_sessions',session_key::text);
end $$;

create function public.admin_restore_holiday(holiday_key uuid) returns void
language plpgsql security definer set search_path='' as $$
declare event_day date;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 update public.college_events set active=true where id=holiday_key and not active and not weekly
  and event_date>=attendx.college_day() returning event_date into event_day;
 if not found then raise exception 'Choose a withdrawn holiday dated today or later'; end if;
 perform attendx.refresh_holiday_rosters(event_day);
end $$;

create function public.admin_set_catalog_active(resource text, item_key uuid, enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
declare changed int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if resource is null or resource not in ('branches','lab_groups','subjects','lab_components') or enabled is null
 then raise exception 'Choose a supported catalog item'; end if;
 execute format('update public.%I set active=$1 where id=$2',resource) using enabled,item_key;
 get diagnostics changed=row_count;
 if changed=0 then raise exception 'Catalog item not found'; end if;
end $$;

create or replace function attendx.has_session(session_key uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
  where r.session_id=session_key and r.student_id=auth.uid() and s.removed_at is null)
$$;

revoke all on function public.admin_recovery_status(),public.admin_backup_and_reset(text),
 public.admin_saved_backup(text),public.admin_restore_saved_section(text),public.admin_archive_session(uuid),
 public.admin_restore_session(uuid),public.admin_restore_holiday(uuid),public.admin_set_catalog_active(text,uuid,boolean)
 from public,anon,authenticated;
grant execute on function public.admin_recovery_status(),public.admin_backup_and_reset(text),
 public.admin_saved_backup(text),public.admin_restore_saved_section(text),public.admin_archive_session(uuid),
 public.admin_restore_session(uuid),public.admin_restore_holiday(uuid),public.admin_set_catalog_active(text,uuid,boolean)
 to authenticated;

create or replace view public.attendance_history with (security_invoker=true) as
 select r.session_id,r.student_id,r.branch_id,r.lab_group_id,s.subject_id,s.component_id,s.kind,s.local_date,
 s.starts_at,s.ends_at,s.opens_at,s.closes_at,s.location,s.teacher,s.state,
 attendx.projected_status(s.state,r.exclusion,a.status) as attendance_status,
 s.state<>'cancelled' and r.exclusion is null and a.status is not null
 and (s.state='conducted' or s.ends_at<=now()) as counted,
 a.recorded_at,sub.name as subject_name,sub.code as subject_code,comp.name as component_name,
 (select string_agg(b.name,' + ' order by b.name) from public.session_branches sb join public.branches b on b.id=sb.branch_id where sb.session_id=s.id) branches,
 (select string_agg(g.name,', ' order by g.name) from public.session_lab_groups sg join public.lab_groups g on g.id=sg.lab_group_id where sg.session_id=s.id) lab_groups,
 s.local_date=public.attendx_today() and s.state<>'cancelled' and r.exclusion is null as can_mark
 from public.session_roster r join public.class_sessions s on s.id=r.session_id join public.subjects sub on sub.id=s.subject_id
 left join public.lab_components comp on comp.id=s.component_id left join public.attendance a using(session_id,student_id)
 where s.removed_at is null;
create function public.admin_undo_attendance_change(audit_key bigint) returns void
language plpgsql security definer set search_path='' as $$
declare entry public.admin_audit_logs; mark public.attendance;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into entry from public.admin_audit_logs where id=audit_key and entity='attendance'
  and action='UPDATE' and after_data->>'correction_reason' is not null;
 if not found then raise exception 'Choose an attendance correction to undo'; end if;
 select * into mark from public.attendance where session_id=(entry.after_data->>'session_id')::uuid
  and student_id=(entry.after_data->>'student_id')::uuid for update;
 if not found or to_jsonb(mark) is distinct from entry.after_data then
  raise exception 'The attendance record has changed since this correction';
 end if;
 update public.attendance set status=(entry.before_data->>'status')::public.attendance_state,
  recorded_by=(entry.before_data->>'recorded_by')::uuid,
  correction_reason=entry.before_data->>'correction_reason',updated_at=now()
 where session_id=mark.session_id and student_id=mark.student_id;
end $$;
revoke all on function public.admin_undo_attendance_change(bigint) from public,anon,authenticated;
grant execute on function public.admin_undo_attendance_change(bigint) to authenticated;

notify pgrst, 'reload schema';
commit;

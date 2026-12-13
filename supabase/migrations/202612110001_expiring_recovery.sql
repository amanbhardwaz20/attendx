begin;

alter table attendx.section_resets add column expires_at timestamptz;
update attendx.section_resets set expires_at=reset_at+interval '24 hours';
alter table attendx.section_resets alter column expires_at set not null;
create index section_reset_expiry on attendx.section_resets(expires_at);

create function attendx.purge_expired_recovery() returns integer
language plpgsql security definer set search_path='' as $$
declare removed int;
begin
 with expired as (
  select section from attendx.section_resets where expires_at<=clock_timestamp() for update skip locked
 )
 delete from attendx.section_resets r using expired e where e.section=r.section;
 get diagnostics removed=row_count;
 return removed;
end $$;
revoke all on function attendx.purge_expired_recovery() from public,anon,authenticated;

create or replace function attendx.audit() returns trigger language plpgsql security definer set search_path = '' as $$
declare old_row jsonb; new_row jsonb; row_data jsonb;
begin
 if tg_op <> 'INSERT' then old_row := to_jsonb(old); end if;
 if tg_op <> 'DELETE' then new_row := to_jsonb(new); end if;
 row_data := coalesce(new_row,old_row);
 if current_setting('attendx.bulk_maintenance',true) is distinct from 'active'
  and exists(select 1 from public.profiles where id=auth.uid() and role='super_admin') then
  insert into public.admin_audit_logs(actor,action,entity,record_key,before_data,after_data)
  values(auth.uid(),tg_op,tg_table_name,coalesce(row_data->>'id',row_data->>'session_id',row_data->>'student_id'),old_row,new_row);
 end if;
 return coalesce(new,old);
end $$;

create function attendx.reset_section(backup jsonb, confirmation text, save_copy boolean) returns void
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


create or replace function public.admin_restore_section(backup jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare chosen text:=backup->>'section'; tables text[]:=attendx.backup_tables(backup->>'section');
 receipt attendx.section_resets; item text; audit_setting text:=current_setting('attendx.bulk_maintenance',true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into receipt from attendx.section_resets r where r.section=chosen for update;
 if found and receipt.expires_at<=clock_timestamp()
 then raise exception 'The 24-hour recovery window has expired'; end if;
 if not found or tables is null or receipt.backup_digest is distinct from attendx.backup_digest(backup)
 then raise exception 'Choose the original backup from this project and reset'; end if;
 if receipt.reset_digest is distinct from attendx.backup_digest(attendx.section_data(chosen))
 then raise exception 'This section changed since the reset. Contact the database owner to merge the records safely'; end if;
 perform set_config('attendx.bulk_maintenance','active',true);
 if chosen='students' then
  update public.profiles p set status=b.status,maintenance_archived=b.maintenance_archived,updated_at=now()
   from jsonb_to_recordset(backup->'data'->'accounts') b(id uuid,status public.approval_state,maintenance_archived boolean)
   where p.id=b.id and p.role='student';
  update auth.users u set banned_until=b.banned_until,updated_at=now()
   from jsonb_to_recordset(backup->'data'->'accounts') b(id uuid,banned_until timestamptz) where u.id=b.id;
  update public.registration_requests r set status=b.registration_status
   from jsonb_to_recordset(backup->'data'->'accounts') b(id uuid,registration_status public.approval_state)
   where r.student_id=b.id and b.registration_status is not null;
  perform attendx.refresh_student(p.id) from public.profiles p where p.role='student' and p.status='approved';
 else
  foreach item in array tables loop
   execute format('insert into %1$s select * from jsonb_populate_recordset(null::%1$s,$1)',item)
    using backup->'data'->item;
  end loop;
  if chosen='holidays' then perform attendx.refresh_holiday_rosters(); end if;
 end if;
 perform set_config('attendx.bulk_maintenance',coalesce(audit_setting,''),true);
 delete from attendx.section_resets r where r.section=chosen;
 insert into public.admin_audit_logs(actor,action,entity) values(auth.uid(),'restore_section',chosen);
end $$;


revoke all on function attendx.reset_section(jsonb,text,boolean) from public,anon,authenticated;
create or replace function public.admin_reset_section(backup jsonb, confirmation text) returns void
language sql security definer set search_path='' as $$
 select attendx.reset_section(backup,confirmation,false)
$$;

create or replace function public.admin_backup_and_reset(section_key text) returns void
language plpgsql security definer set search_path='' as $$
declare backup jsonb;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 backup:=public.admin_export_section(section_key);
 perform attendx.reset_section(backup,'RESET '||upper(section_key),true);
end $$;

create or replace function public.admin_recovery_status() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return coalesce((select jsonb_object_agg(section,jsonb_build_object(
  'saved_at',reset_at,'expires_at',expires_at,'has_saved_backup',saved_backup is not null
 )) from attendx.section_resets where expires_at>statement_timestamp()),'{}'::jsonb);
end $$;

create or replace function public.admin_saved_backup(section_key text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare backup jsonb;
begin
 perform attendx.require_admin();
 select saved_backup into backup from attendx.section_resets where section=section_key and expires_at>statement_timestamp();
 if backup is null then raise exception 'No backup is available. Recovery backups expire after 24 hours'; end if;
 return backup;
end $$;

-- Hosted projects can schedule the cleanup. Local test databases may omit pg_cron.
do $$
begin
 if to_regprocedure('cron.schedule(text,text,text)') is null
  and exists(select 1 from pg_available_extensions where name='pg_cron')
 then execute 'create extension if not exists pg_cron with schema pg_catalog'; end if;
 if to_regprocedure('cron.schedule(text,text,text)') is not null then
  perform cron.schedule('attendx-expire-recovery','* * * * *','select attendx.purge_expired_recovery()');
 end if;
end $$;
do $$ begin perform attendx.purge_expired_recovery(); end $$;

notify pgrst, 'reload schema';
commit;

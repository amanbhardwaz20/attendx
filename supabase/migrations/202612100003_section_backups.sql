begin;

alter table public.profiles add column maintenance_archived boolean not null default false;
create table attendx.section_resets(
 section text primary key, backup_digest text not null, reset_digest text not null,
 reset_at timestamptz not null default now()
);
revoke all on attendx.section_resets from public,anon,authenticated;

-- Ordered parent-first for restore. Reset deletes in reverse order.
create function attendx.backup_tables(section text) returns text[]
language sql immutable set search_path='' as $$
 select case section
 when 'attendance' then array['public.attendance']
 when 'subjects' then array['public.subjects','public.subject_branches','public.subject_lab_groups','public.subject_links','public.lab_components']
 when 'timetable' then array['public.weekly_slots','attendx.weekly_skips','public.class_sessions','public.session_branches',
  'public.session_lab_groups','public.session_cancellation_branches','public.session_cancellation_groups',
  'public.session_roster','public.attendance','public.attendance_correction_requests']
 when 'holidays' then array['public.weekly_holidays','attendx.weekly_holiday_exceptions','public.college_events',
  'public.event_branches','public.event_lab_groups']
 when 'students' then array[]::text[]
 end
$$;

create function attendx.section_data(section text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare tables text[]:=attendx.backup_tables(section); item text; records jsonb; snapshot jsonb:='{}';
begin
 if tables is null then raise exception 'Choose a supported section'; end if;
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

create function attendx.backup_digest(data jsonb) returns text
language sql stable set search_path='' as $$
 select encode(sha256(convert_to(data::text,'UTF8')),'hex')
$$;

create function public.admin_export_section(section text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare document jsonb;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 document:=jsonb_build_object('format','attendx-section-v1','section',section,'data',attendx.section_data(section));
 if octet_length(document::text)>8000000 then raise exception 'This section is too large for the app exporter. Use a Supabase database backup'; end if;
 return document;
end $$;

create function public.admin_reset_section(backup jsonb, confirmation text) returns void
language plpgsql security definer set search_path='' as $$
declare chosen text:=backup->>'section'; tables text[]:=attendx.backup_tables(backup->>'section'); n int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if tables is null or confirmation is distinct from 'RESET '||upper(chosen)
 then raise exception 'Enter the exact reset confirmation'; end if;
 if exists(select 1 from attendx.section_resets r where r.section=chosen)
 then raise exception 'Restore or close the existing reset before starting another'; end if;
 if backup is distinct from public.admin_export_section(chosen)
 then raise exception 'This backup is outdated or does not match the current section. Export a new backup'; end if;
 if chosen='subjects' and (exists(select 1 from public.class_sessions) or exists(select 1 from public.weekly_slots))
 then raise exception 'Back up and reset Timetable before deleting subjects. Restore Subjects before restoring Timetable'; end if;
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
 insert into attendx.section_resets(section,backup_digest,reset_digest)
 values(chosen,attendx.backup_digest(backup),attendx.backup_digest(attendx.section_data(chosen)));
 insert into public.admin_audit_logs(actor,action,entity) values(auth.uid(),'reset_section',chosen);
end $$;

create function public.admin_restore_section(backup jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare chosen text:=backup->>'section'; tables text[]:=attendx.backup_tables(backup->>'section');
 receipt attendx.section_resets; item text;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into receipt from attendx.section_resets r where r.section=chosen for update;
 if not found or tables is null or receipt.backup_digest is distinct from attendx.backup_digest(backup)
 then raise exception 'Choose the original backup from this project and reset'; end if;
 if receipt.reset_digest is distinct from attendx.backup_digest(attendx.section_data(chosen))
 then raise exception 'This section changed since the reset. Contact the database owner to merge the records safely'; end if;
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
 delete from attendx.section_resets r where r.section=chosen;
 insert into public.admin_audit_logs(actor,action,entity) values(auth.uid(),'restore_section',chosen);
end $$;

create function public.admin_close_section_reset(section_key text, confirmation text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if confirmation is distinct from 'CLOSE '||upper(section_key)
 then raise exception 'Enter the exact close confirmation'; end if;
 delete from attendx.section_resets where section=section_key;
 if not found then raise exception 'There is no open reset for this section'; end if;
 insert into public.admin_audit_logs(actor,action,entity) values(auth.uid(),'close_section_reset',section_key);
end $$;

revoke all on function attendx.backup_tables(text),attendx.section_data(text),attendx.backup_digest(jsonb),
 public.admin_export_section(text),public.admin_reset_section(jsonb,text),public.admin_restore_section(jsonb),
 public.admin_close_section_reset(text,text) from public,anon,authenticated;
grant execute on function public.admin_export_section(text),public.admin_reset_section(jsonb,text),public.admin_restore_section(jsonb),
 public.admin_close_section_reset(text,text) to authenticated;
create or replace function public.admin_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg public.app_settings; day date; result jsonb;
begin
 perform attendx.require_admin(); select * into cfg from public.app_settings; day:=(now() at time zone cfg.timezone)::date;
 with totals as (
  select r.student_id,count(*) total,count(*) filter(where a.status='present') attended
  from public.session_roster r join public.class_sessions s on s.id=r.session_id
  left join public.attendance a using(session_id,student_id)
  where r.exclusion is null and a.status is not null and s.state<>'cancelled'
  and (s.state='conducted' or s.ends_at<=now()) group by r.student_id
 )
 select jsonb_build_object('students',(select count(*) from public.profiles where role='student' ),
 'branches',(select count(*) from public.branches where active),'groups',(select count(*) from public.lab_groups where active),
 'sessions',(select count(*) from public.class_sessions where local_date=day and state<>'cancelled'),
 'pending',(select count(*) from public.registration_requests where status='pending'),
 'below',(select count(*) from totals where attended*10000<total*cfg.threshold_bps),
 'total',coalesce((select sum(total) from totals),0),'attended',coalesce((select sum(attended) from totals),0),
 'audit',coalesce((select jsonb_agg(to_jsonb(l)) from (select * from public.admin_audit_logs order by id desc limit 6) l),'[]')) into result;
 return result;
end $$;

notify pgrst, 'reload schema';
commit;

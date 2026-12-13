begin;

-- Preserve course assignments when resetting and restoring the Subjects catalog.
create or replace function attendx.backup_tables(section text) returns text[]
language sql immutable set search_path='' as $$
 select case section
 when 'attendance' then array['public.attendance']
 when 'subjects' then array['public.subjects','public.subject_branches','public.subject_lab_groups','public.subject_links','public.lab_components','public.semester_subjects']
 when 'timetable' then array['public.weekly_slots','attendx.weekly_skips','public.class_sessions','public.session_branches',
  'public.session_lab_groups','public.session_cancellation_branches','public.session_cancellation_groups',
  'public.session_roster','public.attendance','public.attendance_correction_requests']
 when 'holidays' then array['public.weekly_holidays','attendx.weekly_holiday_exceptions','public.college_events',
  'public.event_branches','public.event_lab_groups']
 when 'students' then array[]::text[]
 end
$$;

create function public.admin_recovery_dashboard() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare timetable_lock text; subjects_lock text;
begin
 perform attendx.require_admin();
 if exists(select 1 from public.semesters where closed_at is not null) then
  timetable_lock:='Finalized semester history is protected. End weekly plans or manage individual classes in Timetable.';
 end if;
 if exists(select 1 from public.exam_papers) then
  subjects_lock:='Subjects already used by exam papers are protected. Archive subjects individually.';
 elsif exists(select 1 from public.class_sessions) or exists(select 1 from public.weekly_slots) then
  subjects_lock:='Existing classes use this catalog. Archive individual subjects or clear the timetable first.';
 end if;
 return jsonb_build_object('sections',public.admin_recovery_status(),
  'blocked_resets',jsonb_strip_nulls(jsonb_build_object('timetable',timetable_lock,'subjects',subjects_lock)));
end $$;

-- Return the server's JSON as text so browser number conversion cannot change its digest.
create function public.admin_export_backup_text(section_key text, saved_copy boolean) returns text
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 if saved_copy then return public.admin_saved_backup(section_key)::text; end if;
 return public.admin_export_section(section_key)::text;
end $$;

create function public.admin_restore_backup_text(section_key text, file_text text) returns void
language plpgsql security definer set search_path='' as $$
declare document jsonb;
begin
 perform attendx.require_admin();
 if file_text is null or octet_length(file_text)>8000000 then
  raise exception 'Choose a valid AttendX backup file under 8 MB'; end if;
 begin document:=file_text::jsonb;
 exception when invalid_text_representation then raise exception 'Choose a valid AttendX JSON backup'; end;
 if document->>'format' is distinct from 'attendx-section-v1' or document->>'section' is distinct from section_key
 then raise exception 'Choose the matching backup file for this section'; end if;
 perform public.admin_restore_section(document);
end $$;

alter table public.exam_papers add column starts_at time;
alter table public.exam_papers add column ends_at time;
alter table public.exam_papers add constraint paper_time_range
 check ((starts_at is null and ends_at is null) or (starts_at is not null and ends_at is not null and ends_at>starts_at));

create or replace function public.admin_restore_section(backup jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare chosen text:=backup->>'section'; tables text[]:=attendx.backup_tables(backup->>'section');
 receipt attendx.section_resets; item text; current_snapshot jsonb; audit_setting text:=current_setting('attendx.bulk_maintenance',true);
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into receipt from attendx.section_resets r where r.section=chosen for update;
 if found and receipt.expires_at<=clock_timestamp()
 then raise exception 'The 24-hour recovery window has expired'; end if;
 if not found or tables is null or receipt.backup_digest is distinct from attendx.backup_digest(backup)
 then raise exception 'Choose the original backup from this project and reset'; end if;
 current_snapshot:=attendx.section_data(chosen);
 -- Older subject backups did not include this table. Restore them only if
 -- no new semester assignments would be lost or changed.
 if chosen='subjects' and not ((backup->'data') ? 'public.semester_subjects')
  and current_snapshot->'public.semester_subjects'='[]'::jsonb then
  current_snapshot:=current_snapshot-'public.semester_subjects';
  tables:=array_remove(tables,'public.semester_subjects');
 end if;
 if receipt.reset_digest is distinct from attendx.backup_digest(current_snapshot)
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



create or replace function public.admin_exam_period(data jsonb) returns uuid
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
 if data->>'semester_id' is not null and not exists(select 1 from public.semesters t
  where t.id=(data->>'semester_id')::uuid and first_day>=t.starts_on and last_day<=t.ends_on and t.closed_at is null)
 then raise exception 'Keep exam dates within the selected semester'; end if;
 if existing.id is not null and exists(select 1 from public.exam_papers p
  where p.period_id=existing.id and p.exam_date not between first_day and last_day)
 then raise exception 'Keep the exam period wide enough to include its subject papers'; end if;
 if enabled and exists(
  select 1 from public.exam_periods e where e.active and e.id<>period_id
   and daterange(e.starts_on,e.ends_on,'[]') && daterange(first_day,last_day,'[]')
 ) then raise exception 'This overlaps another exam period. Edit that period or choose different dates'; end if;
 insert into public.exam_periods(id,title,starts_on,ends_on,details,active) values(period_id,caption,first_day,last_day,notes,enabled)
 on conflict(id) do update set title=excluded.title,starts_on=excluded.starts_on,ends_on=excluded.ends_on,
  details=excluded.details,active=excluded.active,updated_at=now();
 return period_id;
end $$;



create or replace function public.admin_exam_paper(data jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare paper public.exam_papers; period public.exam_periods;
 course uuid:=(data->>'subject_id')::uuid; branch_key uuid:=(data->>'branch_id')::uuid;
 group_key uuid:=(data->>'lab_group_id')::uuid;
 opening time:=nullif(data->>'starts_at','')::time; closing time:=nullif(data->>'ends_at','')::time;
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
 if not exists(select 1 from public.subjects where id=course and active)
 or (branch_key is not null and not exists(select 1 from public.branches where id=branch_key and active))
 or (group_key is not null and not exists(select 1 from public.lab_groups where id=group_key and active))
 then raise exception 'Choose an active subject, branch and lab group'; end if;
 if (branch_key is not null and exists(select 1 from public.subject_branches where subject_id=course)
  and not exists(select 1 from public.subject_branches where subject_id=course and branch_id=branch_key))
 or (group_key is not null and exists(select 1 from public.subject_lab_groups where subject_id=course)
  and not exists(select 1 from public.subject_lab_groups where subject_id=course and lab_group_id=group_key))
 then raise exception 'The subject is unavailable for that branch or lab group'; end if;
 if period.semester_id is not null and exists(select 1 from public.semester_subjects where semester_id=period.semester_id)
 and not exists(select 1 from public.semester_subjects where semester_id=period.semester_id and subject_id=course)
 then raise exception 'Choose a subject assigned to this semester'; end if;
 if (opening is null)<>(closing is null) or closing<=opening
 then raise exception 'Enter both exam times and make the end later than the start'; end if;
 insert into public.exam_papers(period_id,exam_date,subject_id,branch_id,lab_group_id,starts_at,ends_at)
 values(period.id,(data->>'exam_date')::date,course,branch_key,group_key,opening,closing) returning * into paper;
 return paper.id;
end $$;



create function public.admin_publish_exam_plan(period_data jsonb, first_paper jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare uid uuid;
begin
 perform attendx.require_admin();
 uid:=public.admin_exam_period(period_data);
 if first_paper is not null and first_paper<>'null'::jsonb then
  perform public.admin_exam_paper((first_paper-'id')||jsonb_build_object('period_id',uid));
 end if;
 return uid;
end $$;
revoke all on function public.admin_recovery_dashboard(),public.admin_export_backup_text(text,boolean),
 public.admin_restore_backup_text(text,text),public.admin_publish_exam_plan(jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.admin_recovery_dashboard(),public.admin_export_backup_text(text,boolean),
 public.admin_restore_backup_text(text,text),public.admin_publish_exam_plan(jsonb,jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;

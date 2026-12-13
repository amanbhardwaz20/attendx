begin;

-- Student Auth users are provisioned by the Edge Function. The student never
-- enters an email address. Auth still manages password hashing and sessions.
create or replace function attendx.prepare_student_auth() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if coalesce(new.raw_app_meta_data->>'attendx_student','false')='true' then
  if new.email is null or new.email !~ '^student-[0-9a-f]{32}@id\.attendx\.invalid$'
  then raise exception 'Invalid internal student identity'; end if;
  new.banned_until := '2099-01-01 00:00:00+00';
 elsif coalesce(new.raw_user_meta_data,'{}') ?| array['full_name','enrollment','branch_id','lab_group_id']
  and coalesce(new.raw_user_meta_data,'{}') ? 'enrollment'
 then raise exception 'Submit student registrations through AttendX';
 end if;
 return new;
end $$;
revoke all on function attendx.prepare_student_auth() from public,anon,authenticated;
create trigger attendx_prepare_student_auth before insert on auth.users
for each row execute function attendx.prepare_student_auth();

create or replace function attendx.register_user() returns trigger
language plpgsql security definer set search_path='' as $$
declare m jsonb := coalesce(new.raw_user_meta_data,'{}');
 branch_key uuid; group_key uuid;
begin
 if coalesce(new.raw_app_meta_data->>'attendx_student','false')<>'true' then return new; end if;
 perform attendx.schedule_lock();
 branch_key := (m->>'branch_id')::uuid;
 group_key := (m->>'lab_group_id')::uuid;
 if not exists(select 1 from public.branches where id=branch_key and active)
 or not exists(select 1 from public.lab_groups where id=group_key and active)
 then raise exception 'Choose an active branch and lab group'; end if;
 insert into public.profiles(id,full_name,email,enrollment,branch_id,lab_group_id,status)
 values(new.id,trim(m->>'full_name'),lower(new.email),upper(trim(m->>'enrollment')),branch_key,group_key,'pending');
 insert into public.registration_requests(student_id,status) values(new.id,'pending');
 return new;
end $$;

create or replace function attendx.confirm_user() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.profiles where id=new.id and role='student') then return new; end if;
 perform attendx.schedule_lock();
 if new.email is null then raise exception 'Student identity is required'; end if;
 update public.profiles set email=lower(new.email),updated_at=now()
 where id=new.id and email is distinct from lower(new.email);
 if new.email_confirmed_at is not null then perform attendx.refresh_student(new.id); end if;
 return new;
end $$;

create or replace function public.admin_decide(student_key uuid, decision public.approval_state, explanation text default null)
returns void language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if decision is null or decision='pending' or (decision='rejected' and coalesce(length(trim(explanation)),0)<3)
 or coalesce(length(explanation),0)>500 then raise exception 'Choose a decision and include a rejection reason'; end if;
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

create or replace function public.admin_settings(data jsonb) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from pg_timezone_names where name=data->>'timezone') then raise exception 'Enter a valid IANA time zone'; end if;
 update public.app_settings set timezone=data->>'timezone',threshold_bps=(data->>'threshold_bps')::int,
  approval_required=true,email_domain=null,mark_before=(data->>'mark_before')::int,
  mark_after=(data->>'mark_after')::int,updated_at=now();
end $$;
update public.app_settings set approval_required=true,email_domain=null;
update auth.users u set banned_until='2099-01-01 00:00:00+00',updated_at=now()
 from public.profiles p where p.id=u.id and p.role='student' and p.status<>'approved' and u.banned_until is distinct from '2099-01-01 00:00:00+00'::timestamptz;

-- This private RPC can resolve an existing email-based student's ID as well.
create function public.student_auth_identity(college_id text)
returns text language sql stable security definer set search_path='' as $$
 select u.email from public.profiles p join auth.users u on u.id=p.id
 where p.enrollment=upper(trim(college_id)) and p.role='student' and p.status='approved'
$$;
revoke all on function public.student_auth_identity(text) from public,anon,authenticated;
grant execute on function public.student_auth_identity(text) to service_role;

create function public.staff_auth_identity(admin_email text)
returns text language sql stable security definer set search_path='' as $$
 select u.email from public.profiles p join auth.users u on u.id=p.id
 where lower(u.email)=lower(trim(admin_email)) and p.role='super_admin' and p.status='approved'
$$;
revoke all on function public.staff_auth_identity(text) from public,anon,authenticated;
grant execute on function public.staff_auth_identity(text) to service_role;

create function public.admin_begin_student_password_reset(student_key uuid) returns uuid
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 if not exists(select 1 from public.profiles where id=student_key and role='student')
 then raise exception 'Student not found'; end if;
 insert into public.admin_audit_logs(actor,action,entity,record_key)
 values(auth.uid(),'password_reset_requested','profiles',student_key::text);
 return student_key;
end $$;
revoke all on function public.admin_begin_student_password_reset(uuid) from public,anon,authenticated;
grant execute on function public.admin_begin_student_password_reset(uuid) to authenticated;

create table attendx.auth_attempts (
 action text not null, bucket_key text not null, bucket timestamptz not null,
 attempts int not null default 1, primary key(action,bucket_key,bucket)
);
revoke all on attendx.auth_attempts from public,anon,authenticated;
create function public.allow_student_auth(action_name text, digest_key text)
returns boolean language plpgsql security definer set search_path='' as $$
declare period_start timestamptz; attempts_count int; maximum int;
begin
 if action_name not in ('login','register','login_id') or digest_key !~ '^[a-f0-9]{64}$' then return false; end if;
 maximum:=case action_name when 'register' then 20 when 'login_id' then 20 else 90 end;
 period_start:=date_bin(interval '15 minutes',clock_timestamp(),'2026-01-01 00:00:00+00');
 insert into attendx.auth_attempts(action,bucket_key,bucket) values(action_name,digest_key,period_start)
 on conflict(action,bucket_key,bucket) do update set attempts=least(attendx.auth_attempts.attempts+1,1000)
 returning attempts into attempts_count;
 if attempts_count=1 and random()<0.02 then delete from attendx.auth_attempts where bucket<period_start-interval '1 hour'; end if;
 return attempts_count<=maximum;
end $$;
revoke all on function public.allow_student_auth(text,text) from public,anon,authenticated;
grant execute on function public.allow_student_auth(text,text) to service_role;

create function attendx.notify_new_registration() returns trigger
language plpgsql security definer set search_path='' as $$
declare applicant public.profiles;
begin
 if new.status<>'pending' then return new; end if;
 select * into applicant from public.profiles where id=new.student_id;
 insert into public.notifications(student_id,category,title,body)
 select id,'approval_request','Student application awaiting approval',applicant.full_name||' · '||applicant.enrollment
 from public.profiles where role='super_admin' and status='approved';
 return new;
end $$;
revoke all on function attendx.notify_new_registration() from public,anon,authenticated;
create trigger attendx_admin_application_alert after insert on public.registration_requests
for each row execute function attendx.notify_new_registration();
-- Backfill pending requests once for the upgraded project.
insert into public.notifications(student_id,category,title,body)
select admin.id,'approval_request','Student application awaiting approval',p.full_name||' · '||p.enrollment
from public.registration_requests r join public.profiles p on p.id=r.student_id
cross join public.profiles admin
where r.status='pending' and admin.role='super_admin' and admin.status='approved';

create function public.admin_approval_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return jsonb_build_object(
  'pending',(select count(*) from public.registration_requests where status='pending'),
  'recent',coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
   select p.full_name,p.enrollment,r.created_at,b.name branch,g.name lab_group
   from public.registration_requests r join public.profiles p on p.id=r.student_id
   join public.branches b on b.id=p.branch_id join public.lab_groups g on g.id=p.lab_group_id
   where r.status='pending' order by r.created_at desc limit 6
  ) q),'[]'::jsonb));
end $$;

create function attendx.is_approved_student() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles where id=auth.uid() and role='student' and status='approved')
$$;
revoke all on function attendx.is_approved_student() from public,anon,authenticated;
grant execute on function attendx.is_approved_student() to authenticated;
create or replace function attendx.has_session(session_key uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select attendx.is_approved_student() and exists(
  select 1 from public.session_roster where session_id=session_key and student_id=auth.uid()
 )
$$;
alter policy own_roster on public.session_roster using (student_id=(select auth.uid()) and (select attendx.is_approved_student()));
alter policy own_attendance on public.attendance using (student_id=(select auth.uid()) and (select attendx.is_approved_student()));

create function public.student_history(
 from_day date, to_day date, subject_key uuid default null, component_key uuid default null,
 status_filter public.attendance_state default null, kind_filter public.session_kind default null
) returns setof public.attendance_history
language sql stable security definer set search_path='' as $$
 select h.* from public.attendance_history h
 where attendx.is_approved_student() and h.student_id=auth.uid()
 and h.local_date between from_day and to_day
 and (subject_key is null or h.subject_id=subject_key)
 and (component_key is null or h.component_id=component_key)
 and (status_filter is null or h.attendance_status=status_filter)
 and (kind_filter is null or h.kind=kind_filter)
 order by h.starts_at,h.session_id
$$;
-- Summary already scopes every result to auth.uid(); this wrapper also gates inactive accounts.
create function public.student_summary(from_day date default null,to_day date default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 return public.my_summary(from_day,to_day);
end $$;


create function public.student_overview(today date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 return jsonb_build_object(
 'summary', public.my_summary(),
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

create function public.admin_remove_subject(subject_key uuid) returns text
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from public.subjects where id=subject_key) then raise exception 'Subject not found'; end if;
 if exists(select 1 from public.class_sessions where subject_id=subject_key)
 or exists(select 1 from public.lab_components where subject_id=subject_key) then
  update public.subjects set active=false where id=subject_key;
  return 'archived';
 end if;
 delete from public.subject_branches where subject_id=subject_key;
 delete from public.subjects where id=subject_key;
 return 'deleted';
end $$;

create function public.admin_remove_session(session_key uuid) returns text
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found then raise exception 'Session not found'; end if;
 if item.state<>'scheduled' or item.opens_at<=clock_timestamp()
 or exists(select 1 from public.attendance where session_id=session_key)
 or exists(select 1 from public.session_cancellation_branches where session_id=session_key)
 or exists(select 1 from public.session_cancellation_groups where session_id=session_key)
 then raise exception 'Only unchanged future sessions can be deleted. Use cancellation to preserve the history.'; end if;
 insert into public.notifications(student_id,category,title,body)
 select student_id,'timetable','Class removed from timetable',
   (select name from public.subjects where id=item.subject_id)||' · '||item.local_date::text
 from public.session_roster where session_id=session_key;
 delete from public.session_roster where session_id=session_key;
 delete from public.session_branches where session_id=session_key;
 delete from public.session_lab_groups where session_id=session_key;
 delete from public.class_sessions where id=session_key;
 return 'deleted';
end $$;
revoke all on function public.student_history(date,date,uuid,uuid,public.attendance_state,public.session_kind),
 public.student_summary(date,date),public.student_overview(date),public.admin_approval_queue(),public.admin_remove_subject(uuid),
 public.admin_remove_session(uuid) from public,anon,authenticated;
grant execute on function public.student_history(date,date,uuid,uuid,public.attendance_state,public.session_kind),
 public.student_summary(date,date),public.student_overview(date),public.admin_approval_queue(),public.admin_remove_subject(uuid),
 public.admin_remove_session(uuid) to authenticated;
notify pgrst,'reload schema';
commit;

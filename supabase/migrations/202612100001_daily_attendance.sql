begin;

-- Use the college's calendar date for attendance, independently of lesson hours.
create function public.attendx_today() returns date
language sql stable security definer set search_path='' as $$
 select attendx.college_day()
$$;
revoke all on function public.attendx_today() from public,anon,authenticated;
grant execute on function public.attendx_today() to authenticated;

create function public.student_set_attendance(session_key uuid, new_status public.attendance_state)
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

create or replace function public.mark_attendance(session_key uuid) returns timestamptz
language sql security definer set search_path='' as $$
 select public.student_set_attendance(session_key,'present')
$$;

create table public.attendance_correction_requests(
 id uuid primary key default gen_random_uuid(),
 session_id uuid not null,student_id uuid not null,
 desired_status public.attendance_state not null check(desired_status in ('present','absent')),
 reason text not null check(length(trim(reason)) between 3 and 500),
 status text not null default 'pending' check(status in ('pending','resolved','declined')),
 created_at timestamptz not null default now(),reviewed_at timestamptz,
 foreign key(session_id,student_id) references public.session_roster on delete cascade
);
create unique index pending_correction_requests on public.attendance_correction_requests(session_id,student_id) where status='pending';
alter table public.attendance_correction_requests enable row level security;
revoke all on public.attendance_correction_requests from public,anon,authenticated;
grant select on public.attendance_correction_requests to authenticated;
create policy own_or_admin_corrections on public.attendance_correction_requests for select to authenticated
 using ((select public.is_admin()) or (student_id=(select auth.uid()) and (select attendx.is_approved_student())));

create function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Choose an attendance status and enter a reason'; end if;
 perform pg_advisory_xact_lock_shared(874623,1);
 if not exists(select 1 from public.session_roster r join public.class_sessions s on s.id=r.session_id
  where r.session_id=session_key and r.student_id=auth.uid() and r.exclusion is null
  and s.state<>'cancelled' and s.local_date<attendx.college_day())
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
  and s.local_date<=attendx.college_day() and r.exclusion is null)
 then raise exception 'Choose an eligible student and a past or current class'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by,correction_reason)
 values(session_key,student_key,new_status,auth.uid(),trim(explanation))
 on conflict(session_id,student_id) do update set status=excluded.status,recorded_by=excluded.recorded_by,
 correction_reason=excluded.correction_reason,updated_at=now();
end $$;

create function public.admin_review_attendance(request_key uuid, accepted boolean)
returns void language plpgsql security definer set search_path='' as $$
declare item public.attendance_correction_requests;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.attendance_correction_requests where id=request_key and status='pending' for update;
 if not found or accepted is null then raise exception 'Choose a pending attendance application'; end if;
 if accepted then perform public.admin_correct(item.session_id,item.student_id,item.desired_status,left('Student request · '||item.reason,500)); end if;
 update public.attendance_correction_requests set status=case when accepted then 'resolved' else 'declined' end,
  reviewed_at=now() where id=request_key;
end $$;

revoke all on function public.student_set_attendance(uuid,public.attendance_state),
 public.student_attendance_request(uuid,public.attendance_state,text),public.admin_review_attendance(uuid,boolean)
 from public,anon,authenticated;
grant execute on function public.student_set_attendance(uuid,public.attendance_state),
 public.student_attendance_request(uuid,public.attendance_state,text),public.admin_review_attendance(uuid,boolean) to authenticated;

-- Admin inbox uses live pending applications. Student messages come only from Publish.
create function attendx.skip_automatic_student_messages() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.category not in ('announcement','notice') and
  exists(select 1 from public.profiles where id=new.student_id and role='student') then return null; end if;
 return new;
end $$;
revoke all on function attendx.skip_automatic_student_messages() from public,anon,authenticated;
create trigger attendx_manual_student_messages before insert on public.notifications
 for each row execute function attendx.skip_automatic_student_messages();
alter policy own_notifications on public.notifications using (
 student_id=(select auth.uid()) and (category in ('announcement','notice') or (select public.is_admin()))
);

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
 left join public.lab_components comp on comp.id=s.component_id left join public.attendance a using(session_id,student_id);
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
  select n.* from public.notifications n where n.student_id=auth.uid() and n.category in ('announcement','notice') order by n.created_at desc limit 3
 ) n),'[]'::jsonb),
 'unread', (select count(*) from public.notifications n where n.student_id=auth.uid() and n.category in ('announcement','notice') and n.read_at is null)
 );
end $$;

create or replace function public.claim_push(batch_size int default 30)
returns table(notification_id uuid,title text,body text,tokens text[],attempts int)
language sql security definer set search_path='' as $$
 with candidates as (
 select o.notification_id from public.push_outbox o join public.notifications n on n.id=o.notification_id
 where n.category in ('announcement','notice') and o.sent_at is null and o.next_attempt<=now() and o.attempts<8
 order by o.next_attempt for update of o skip locked limit greatest(1,least(batch_size,100))
 ), leased as (
 update public.push_outbox o set attempts=o.attempts+1,next_attempt=now()+interval '10 minutes'
 from candidates c where o.notification_id=c.notification_id returning o.notification_id,o.attempts
 )
 select l.notification_id,n.title,n.body,array(select d.token from public.push_devices d where d.student_id=n.student_id),l.attempts
 from leased l join public.notifications n on n.id=l.notification_id
$$;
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
 where s.state<>'cancelled' and r.exclusion is null and a.status is not null
 and (s.state='conducted' or s.ends_at<=now()) and s.local_date between from_day and to_day
 and (dimension<>'combined' or scope.participants>1)
 ), grouped as (select bucket,count(*) n,count(*) filter(where status='present') y,count(*) filter(where status='absent') m from rows group by bucket)
 select bucket,n,y,m,round(100.0*y/n,2) from grouped
 where not below_only or y*10000<n*(select threshold_bps from public.app_settings)
 order by bucket;
end $$;

create or replace function public.admin_finalize(session_key uuid) returns int
language plpgsql security definer set search_path='' as $$
declare item public.class_sessions; inserted int;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.class_sessions where id=session_key for update;
 if not found or item.state<>'scheduled' or item.local_date>=attendx.college_day()
 then raise exception 'A scheduled session can be finalized after the class date'; end if;
 insert into public.attendance(session_id,student_id,status,recorded_by)
 select r.session_id,r.student_id,'absent',auth.uid() from public.session_roster r where r.session_id=session_key and r.exclusion is null
 on conflict do nothing;
 get diagnostics inserted=row_count;
 update public.class_sessions set state='conducted' where id=session_key;
 perform attendx.issue_warning(session_key);
 return inserted;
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
   and r.session_id=s.id and s.state='scheduled' and s.local_date>attendx.college_day();
 end if;
 insert into public.notifications(student_id,category,title,body)
 values(student_key,'registration','Registration '||decision::text,coalesce(explanation,'Your registration has been reviewed.'));
end $$;


create or replace function public.admin_assign_student(student_key uuid, branch_key uuid, group_key uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 if not exists(select 1 from public.branches where id=branch_key and active)
 or not exists(select 1 from public.lab_groups where id=group_key and active) then raise exception 'Choose an active branch and lab group'; end if;
 update public.profiles set branch_id=branch_key,lab_group_id=group_key,updated_at=now() where id=student_key and role='student';
 if not found then raise exception 'Student not found'; end if;
 delete from public.session_roster r using public.class_sessions s where r.student_id=student_key and r.session_id=s.id
 and s.state='scheduled' and s.local_date>attendx.college_day();
 perform attendx.refresh_student(student_key);
 insert into public.notifications(student_id,category,title,body) values(student_key,'timetable','Class assignment updated','Open your timetable to see your updated class assignment.');
end $$;

notify pgrst, 'reload schema';
commit;

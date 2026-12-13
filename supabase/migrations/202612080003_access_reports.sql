begin;
create index session_branches_eligibility on public.session_branches(branch_id,session_id);
create index session_groups_eligibility on public.session_lab_groups(lab_group_id,session_id);
create index session_scope_time on public.class_sessions using gist (tstzrange(starts_at,ends_at,'[)'));

create function attendx.has_session(session_key uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.session_roster where session_id=session_key and student_id=auth.uid())
$$;
create function attendx.has_event(event_key uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce((select attendx.event_matches(event_key,p.branch_id,p.lab_group_id)
 from public.profiles p where p.id=auth.uid() and p.status='approved'),false)
$$;
create function attendx.has_announcement(announcement_key uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.announcement_targets t join public.profiles p on p.id=auth.uid() and p.status='approved'
 where t.announcement_id=announcement_key and ((t.branch_id is null and t.lab_group_id is null)
 or t.branch_id=p.branch_id or t.lab_group_id=p.lab_group_id))
 or exists(select 1 from public.notifications n where n.announcement_id=announcement_key and n.student_id=auth.uid())
$$;

-- Every application table denies mutations through PostgREST. Write RPCs own the transactions.
do $$
declare t text;
begin
 for t in select tablename from pg_tables where schemaname='public' and tablename=any(array[
 'branches','lab_groups','branch_lab_groups','app_settings','profiles','registration_requests','subjects','subject_branches','lab_components',
 'class_sessions','session_branches','session_lab_groups','session_cancellation_branches','session_cancellation_groups','college_events','event_branches','event_lab_groups','session_roster','attendance',
 'announcements','announcement_targets','notifications','push_devices','push_outbox','admin_audit_logs'])
 loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public, anon, authenticated',t);
  if t not in ('push_outbox','push_devices') then
   execute format('grant select on public.%I to authenticated',t);
   execute format('create policy admin_read on public.%I for select to authenticated using ((select public.is_admin()))',t);
  end if;
 end loop;
end $$;
grant select on public.branches,public.lab_groups to anon;
create policy signup_branches on public.branches for select to anon using (active);
create policy signup_lab_groups on public.lab_groups for select to anon using (active);
create policy member_branches on public.branches for select to authenticated using (true);
create policy member_groups on public.lab_groups for select to authenticated using (true);
create policy member_subjects on public.subjects for select to authenticated using (true);
create policy member_components on public.lab_components for select to authenticated using (true);
create policy member_settings on public.app_settings for select to authenticated using (true);
create policy own_profile on public.profiles for select to authenticated using (id=(select auth.uid()));
create policy own_registration on public.registration_requests for select to authenticated using (student_id=(select auth.uid()));
create policy own_sessions on public.class_sessions for select to authenticated using (attendx.has_session(id));
create policy own_session_branches on public.session_branches for select to authenticated using (attendx.has_session(session_id));
create policy own_session_groups on public.session_lab_groups for select to authenticated using (attendx.has_session(session_id));
create policy own_roster on public.session_roster for select to authenticated using (student_id=(select auth.uid()));
create policy own_attendance on public.attendance for select to authenticated using (student_id=(select auth.uid()));
create policy relevant_events on public.college_events for select to authenticated using (attendx.has_event(id));
create policy relevant_announcements on public.announcements for select to authenticated using (attendx.has_announcement(id));
create policy own_notifications on public.notifications for select to authenticated using (student_id=(select auth.uid()));

create function public.registration_policy() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('email_domain',email_domain,'approval_required',approval_required) from public.app_settings
$$;

create view public.attendance_history with (security_invoker=true) as
 select r.session_id,r.student_id,r.branch_id,r.lab_group_id,s.subject_id,s.component_id,s.kind,s.local_date,
 s.starts_at,s.ends_at,s.opens_at,s.closes_at,s.location,s.teacher,s.state,
 attendx.projected_status(s.state,r.exclusion,a.status) as attendance_status,
 s.state='conducted' and r.exclusion is null as counted,
 a.recorded_at,sub.name as subject_name,sub.code as subject_code,comp.name as component_name,
 (select string_agg(b.name,' + ' order by b.name) from public.session_branches sb join public.branches b on b.id=sb.branch_id where sb.session_id=s.id) branches,
 (select string_agg(g.name,', ' order by g.name) from public.session_lab_groups sg join public.lab_groups g on g.id=sg.lab_group_id where sg.session_id=s.id) lab_groups,
 clock_timestamp() between s.opens_at and s.closes_at and s.state='scheduled' and r.exclusion is null and a.status is null as can_mark
 from public.session_roster r join public.class_sessions s on s.id=r.session_id join public.subjects sub on sub.id=s.subject_id
 left join public.lab_components comp on comp.id=s.component_id left join public.attendance a using(session_id,student_id);
revoke all on public.attendance_history from public,anon,authenticated;
grant select on public.attendance_history to authenticated;

create function public.my_summary(from_day date default null, to_day date default null) returns jsonb
language sql stable set search_path='' as $$
 with history as materialized (
  select h.session_id,h.subject_id,h.component_id,h.kind,h.local_date,h.attendance_status
  from public.attendance_history h where h.student_id=auth.uid() and h.counted
  and (from_day is null or h.local_date>=from_day) and (to_day is null or h.local_date<=to_day)
 ), by_subject as (
  select subject_id,count(*) total,count(*) filter(where attendance_status='present') attended,count(*) filter(where attendance_status='absent') missed
  from history group by subject_id
 ), by_component as (
  select component_id,count(*) total,count(*) filter(where attendance_status='present') attended,count(*) filter(where attendance_status='absent') missed
  from history where component_id is not null group by component_id
 ), by_week as (
  select date_trunc('week',local_date::timestamp)::date week,count(*) total,count(*) filter(where attendance_status='present') attended
  from history group by 1 order by 1 desc limit 12
 )
 select jsonb_build_object(
 'total',(select count(*) from history),
 'attended',(select count(*) from history where attendance_status='present'),
 'missed',(select count(*) from history where attendance_status='absent'),
 'subjects',coalesce((select jsonb_agg(to_jsonb(s)||jsonb_build_object('total',coalesce(b.total,0),'attended',coalesce(b.attended,0),'missed',coalesce(b.missed,0)) order by s.name)
   from public.subjects s left join by_subject b on b.subject_id=s.id where b.subject_id is not null
   or exists(select 1 from public.session_roster r join public.class_sessions cs on cs.id=r.session_id where r.student_id=auth.uid() and cs.subject_id=s.id)),'[]'),
 'components',coalesce((select jsonb_agg(to_jsonb(c)||jsonb_build_object('total',coalesce(b.total,0),'attended',coalesce(b.attended,0),'missed',coalesce(b.missed,0)) order by c.name)
   from public.lab_components c left join by_component b on b.component_id=c.id where b.component_id is not null
   or exists(select 1 from public.session_roster r join public.class_sessions cs on cs.id=r.session_id where r.student_id=auth.uid() and cs.component_id=c.id)),'[]'),
 'weeks',coalesce((select jsonb_agg(to_jsonb(w) order by w.week) from by_week w),'[]'))
$$;

create function public.admin_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg public.app_settings; day date; result jsonb;
begin
 perform attendx.require_admin(); select * into cfg from public.app_settings; day:=(now() at time zone cfg.timezone)::date;
 with totals as (
  select r.student_id,count(*) total,count(*) filter(where a.status='present') attended
  from public.session_roster r join public.class_sessions s on s.id=r.session_id and s.state='conducted'
  left join public.attendance a using(session_id,student_id)
  where r.exclusion is null group by r.student_id
 )
 select jsonb_build_object('students',(select count(*) from public.profiles where role='student'),
 'branches',(select count(*) from public.branches where active),'groups',(select count(*) from public.lab_groups where active),
 'sessions',(select count(*) from public.class_sessions where local_date=day and state<>'cancelled'),
 'pending',(select count(*) from public.registration_requests where status='pending'),
 'below',(select count(*) from totals where attended*10000<total*cfg.threshold_bps),
 'total',coalesce((select sum(total) from totals),0),'attended',coalesce((select sum(attended) from totals),0),
 'audit',coalesce((select jsonb_agg(to_jsonb(l)) from (select * from public.admin_audit_logs order by id desc limit 6) l),'[]')) into result;
 return result;
end $$;

create function public.admin_report(dimension text, from_day date, to_day date, below_only boolean default false)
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
 where s.state='conducted' and r.exclusion is null and s.local_date between from_day and to_day
 and (dimension<>'combined' or scope.participants>1)
 ), grouped as (select bucket,count(*) n,count(*) filter(where status='present') y,count(*) filter(where status='absent') m from rows group by bucket)
 select bucket,n,y,m,round(100.0*y/n,2) from grouped
 where not below_only or y*10000<n*(select threshold_bps from public.app_settings)
 order by bucket;
end $$;

-- Push claims are leased so separate workers cannot take the same item at once.
create function public.claim_push(batch_size int default 30)
returns table(notification_id uuid,title text,body text,tokens text[],attempts int)
language sql security definer set search_path='' as $$
 with candidates as (
 select o.notification_id from public.push_outbox o where o.sent_at is null and o.next_attempt<=now() and o.attempts<8
 order by o.next_attempt for update skip locked limit greatest(1,least(batch_size,100))
 ), leased as (
 update public.push_outbox o set attempts=o.attempts+1,next_attempt=now()+interval '10 minutes'
 from candidates c where o.notification_id=c.notification_id returning o.notification_id,o.attempts
 )
 select l.notification_id,n.title,n.body,array(select d.token from public.push_devices d where d.student_id=n.student_id),l.attempts
 from leased l join public.notifications n on n.id=l.notification_id
$$;
create function public.finish_push(notification_key uuid, attempt_number int, error_text text, invalid_tokens text[] default '{}')
returns void language plpgsql security definer set search_path='' as $$
begin
 update public.push_outbox set sent_at=case when error_text is null then now() end,last_error=left(error_text,300),
 next_attempt=now()+make_interval(mins=>least(120,2^greatest(1,attempt_number))::int)
 where notification_id=notification_key and attempts=attempt_number and sent_at is null;
 if found then
  delete from public.push_devices d using public.notifications n where n.id=notification_key and d.student_id=n.student_id and d.token=any(invalid_tokens);
 end if;
end $$;

revoke execute on all functions in schema attendx from public,anon,authenticated;
grant usage on schema attendx to authenticated;
grant execute on function attendx.has_session(uuid),attendx.has_event(uuid),attendx.has_announcement(uuid),
 attendx.projected_status(public.session_state,public.attendance_state,public.attendance_state) to authenticated;
do $$
declare f record;
begin
 for f in select p.oid::regprocedure as signature,p.proname from pg_proc p
 join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (
 p.proname like 'admin\_%' or p.proname in ('is_admin','mark_attendance','update_my_name','registration_policy','read_notification',
 'register_push','unregister_push','my_summary','claim_push','finish_push'))
 loop
  execute format('revoke execute on function %s from public,anon,authenticated',f.signature);
  if f.proname in ('claim_push','finish_push') then execute format('grant execute on function %s to service_role',f.signature);
  else execute format('grant execute on function %s to authenticated',f.signature); end if;
  if f.proname='registration_policy' then execute format('grant execute on function %s to anon',f.signature); end if;
 end loop;
end $$;
do $$
begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') then
  alter publication supabase_realtime add table public.notifications,public.attendance,public.class_sessions,public.session_roster,public.profiles,public.college_events;
 end if;
end $$;
commit;

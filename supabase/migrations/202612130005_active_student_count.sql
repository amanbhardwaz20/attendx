begin;
create or replace function public.admin_summary() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg public.app_settings; day date; result jsonb;
begin
 perform attendx.require_admin(); select * into cfg from public.app_settings; day:=(now() at time zone cfg.timezone)::date;
 with totals as (
  select r.student_id,count(*) total,count(*) filter(where a.status='present') attended
  from public.session_roster r join public.class_sessions s on s.id=r.session_id
  left join public.attendance a using(session_id,student_id)
  where r.exclusion is null and a.status is not null and s.state<>'cancelled' and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam)
  and (s.state='conducted' or s.ends_at<=now()) and (s.attendance_credit_at is null or s.local_date<=attendx.college_day()) group by r.student_id
 )
 select jsonb_build_object('students',(select count(*) from public.profiles where role='student' and not maintenance_archived),
 'branches',(select count(*) from public.branches where active),'groups',(select count(*) from public.lab_groups where active),
 'sessions',(select count(*) from public.class_sessions where local_date=day and state='scheduled' and not attendx.exam_attendance_paused(local_date,count_during_exam)),
 'pending',(select count(*) from public.registration_requests where status='pending'),
 'below',(select count(*) from totals where attended*10000<total*cfg.threshold_bps),
 'total',coalesce((select sum(total) from totals),0),'attended',coalesce((select sum(attended) from totals),0),
 'audit',coalesce((select jsonb_agg(to_jsonb(l)) from (select * from public.admin_audit_logs order by id desc limit 6) l),'[]')) into result;
 return result;
end $$;
commit;

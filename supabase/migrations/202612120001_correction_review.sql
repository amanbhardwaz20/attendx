begin;

alter table public.attendance_correction_requests
 add column if not exists recorded_status public.attendance_state
 check (recorded_status in ('present','absent','pending'));

create or replace function public.student_attendance_request(session_key uuid, new_status public.attendance_state, explanation text)
returns void language plpgsql security definer set search_path='' as $$
declare recorded public.attendance_state;
begin
 if not attendx.is_approved_student() then raise exception 'An approved student account is required' using errcode='42501'; end if;
 if new_status is null or new_status not in ('present','absent') or coalesce(length(trim(explanation)),0) not between 3 and 500
 then raise exception 'Choose an attendance status and enter a reason of 3 to 500 characters'; end if;
 perform pg_advisory_xact_lock_shared(874623,1);
 if exists(select 1 from public.class_sessions c join public.semesters t
  on c.local_date between t.starts_on and t.ends_on where c.id=session_key and t.closed_at is not null)
 then raise exception 'This semester is finalized and its attendance is locked'; end if;
 select coalesce(a.status,'pending'::public.attendance_state) into recorded
 from public.session_roster r join public.class_sessions s on s.id=r.session_id
 left join public.attendance a on a.session_id=r.session_id and a.student_id=r.student_id
 where r.session_id=session_key and r.student_id=auth.uid() and r.exclusion is null
 and s.state<>'cancelled' and s.local_date<attendx.college_day()
 and not attendx.exam_attendance_paused(s.local_date,s.count_during_exam);
 if not found then raise exception 'Corrections can be requested for eligible past sessions only'; end if;
 if recorded=new_status then raise exception 'Attendance is already marked %. Refresh the timetable.', recorded; end if;
 insert into public.attendance_correction_requests(session_id,student_id,desired_status,reason,recorded_status)
 values(session_key,auth.uid(),new_status,trim(explanation),recorded)
 on conflict(session_id,student_id) where status='pending' do update
 set desired_status=excluded.desired_status,reason=excluded.reason,recorded_status=excluded.recorded_status,
     created_at=now();
end $$;

create or replace function public.admin_review_attendance(request_key uuid, accepted boolean)
returns void language plpgsql security definer set search_path='' as $$
declare item public.attendance_correction_requests;
begin
 perform attendx.require_admin(); perform attendx.schedule_lock();
 select * into item from public.attendance_correction_requests where id=request_key and status='pending' for update;
 if not found or accepted is null then raise exception 'Choose a pending attendance application'; end if;
 if accepted and not exists(select 1 from public.attendance a
  where a.session_id=item.session_id and a.student_id=item.student_id and a.status=item.desired_status) then
  perform public.admin_correct(item.session_id,item.student_id,item.desired_status,left('Student request · '||item.reason,500));
 end if;
 update public.attendance_correction_requests set status=case when accepted then 'resolved' else 'declined' end,
  reviewed_at=now() where id=request_key;
end $$;

create or replace function public.admin_support_dashboard()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return jsonb_build_object(
 'attendance', (
  select coalesce(jsonb_agg(to_jsonb(q) order by (q.status='pending') desc,q.created_at desc,q.id), '[]'::jsonb)
  from (
   select r.id,r.status,r.created_at,r.reviewed_at,r.reason,r.desired_status,r.recorded_status,
    attendx.projected_status(s.state,roster.exclusion,
     case when not attendx.exam_attendance_paused(s.local_date,s.count_during_exam) then a.status end) current_status,
    attendx.exam_attendance_paused(s.local_date,s.count_during_exam) exam_paused,
    p.full_name student_name,p.enrollment college_id,p.status account_status,
    b.name class_branch,g.name class_group,sub.name subject_name,sub.code subject_code,
    s.local_date,s.starts_at,s.ends_at,s.kind,s.location,s.teacher,s.attendance_credit_at,
    component.name component_name,term.title semester_title,term.closed_at semester_closed_at
   from public.attendance_correction_requests r
   join public.session_roster roster on (roster.session_id,roster.student_id)=(r.session_id,r.student_id)
   join public.profiles p on p.id=r.student_id
   join public.class_sessions s on s.id=r.session_id
   join public.subjects sub on sub.id=s.subject_id
   join public.branches b on b.id=roster.branch_id
   join public.lab_groups g on g.id=roster.lab_group_id
   left join public.lab_components component on component.id=s.component_id
   left join public.semesters term on term.id=s.semester_id
   left join public.attendance a on (a.session_id,a.student_id)=(r.session_id,r.student_id)
   order by (r.status='pending') desc,r.created_at desc,r.id limit 200
  ) q),
 'support', (
  select coalesce(jsonb_agg(to_jsonb(q) order by (q.status='pending') desc,q.created_at desc,q.id), '[]'::jsonb)
  from (
   select r.id,r.student_id,r.kind,r.status,r.created_at,r.resolved_at,
    p.full_name student_name,p.enrollment college_id,p.status account_status,
    b.name current_branch,g.name current_group,rb.name requested_branch,rg.name requested_group
   from public.student_support_requests r join public.profiles p on p.id=r.student_id
   left join public.branches b on b.id=p.branch_id
   left join public.lab_groups g on g.id=p.lab_group_id
   left join public.branches rb on rb.id=r.requested_branch
   left join public.lab_groups rg on rg.id=r.requested_group
   order by (r.status='pending') desc,r.created_at desc,r.id limit 200
  ) q)
 );
end $$;

revoke all on function public.admin_support_dashboard() from public,anon,authenticated;
grant execute on function public.admin_support_dashboard() to authenticated;
notify pgrst, 'reload schema';
commit;

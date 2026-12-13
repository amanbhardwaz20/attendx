begin;

-- Widen student_workspace_overview sessions and official_holidays across the full active semester.
create or replace function public.student_workspace_overview(p_semester_no int default 1, p_today date default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  cfg public.app_settings;
  prof public.profiles;
  today_d date := coalesce(p_today, attendx.college_day());
  sem_no int := coalesce(p_semester_no, 1);
  sem_info jsonb;
  sem_start date;
  sem_end date;
  official_term_id uuid;
  w_slot_id uuid;
  del_row jsonb;
begin
  if not attendx.is_approved_student() then
    raise exception 'An approved student account is required' using errcode = '42501';
  end if;
  if sem_no not between 1 and 10 then
    raise exception 'Choose a semester between 1 and 10';
  end if;
  select * into cfg from public.app_settings;
  select * into prof from public.profiles where id = uid;

  for w_slot_id in
    select id from public.student_weekly_slots
    where student_id = uid and semester_no = sem_no and active
  loop
    perform attendx.fill_student_slot(w_slot_id);
  end loop;

  sem_info := attendx.student_effective_semester(uid, sem_no);
  sem_start := (sem_info->>'starts_on')::date;
  sem_end := (sem_info->>'effective_end_on')::date;
  official_term_id := nullif(sem_info->>'official_semester_id', '')::uuid;

  select to_jsonb(d) into del_row
  from public.account_deletion_requests d
  where d.student_id = uid and d.status = 'pending'
  order by d.created_at desc
  limit 1;

  return (
    with admin_sessions_raw as (
      select
        h.session_id as id,
        'admin'::text as source,
        true as locked,
        h.subject_id,
        h.subject_name,
        h.subject_code,
        h.kind,
        h.local_date,
        to_char(h.starts_at at time zone cfg.timezone, 'HH24:MI') as start_time,
        to_char(h.ends_at at time zone cfg.timezone, 'HH24:MI') as end_time,
        h.starts_at,
        h.ends_at,
        h.location,
        h.teacher,
        h.state,
        case
          when h.state = 'cancelled' then 'cancelled'::public.attendance_state
          when attendx.holiday(h.local_date, prof.branch_id, prof.lab_group_id) then 'holiday'::public.attendance_state
          when attendx.student_date_blocked(uid, sem_no, h.local_date) in ('sunday','festival','holiday','event','exam') then
            case
              when attendx.student_date_blocked(uid, sem_no, h.local_date) = 'exam' then h.attendance_status
              else 'holiday'::public.attendance_state
            end
          else h.attendance_status
        end as effective_status,
        (
          h.counted
          and attendx.student_date_blocked(uid, sem_no, h.local_date) is null
        ) as counted,
        h.can_mark and attendx.student_date_blocked(uid, sem_no, h.local_date) is null as can_mark,
        h.exam_excluded or attendx.student_date_blocked(uid, sem_no, h.local_date) = 'exam' as exam_excluded,
        attendx.student_date_blocked(uid, sem_no, h.local_date) as block_reason,
        h.recorded_at,
        h.branches,
        h.lab_groups
      from public.attendance_history h
      where h.student_id = uid
        and (
          (official_term_id is not null and h.semester_id = official_term_id and h.local_date <= coalesce(sem_end, h.local_date))
          or (
            official_term_id is null
            and sem_start is not null
            and h.local_date between sem_start and coalesce(sem_end, today_d + 60)
          )
          or (sem_start is null and h.semester_id is null and sem_no = 1)
        )
    ),
    personal_sessions_raw as (
      select
        ss.id,
        'student'::text as source,
        false as locked,
        ss.student_subject_id as subject_id,
        sub.name as subject_name,
        sub.code as subject_code,
        ss.kind,
        ss.local_date,
        to_char(ss.start_time, 'HH24:MI') as start_time,
        to_char(ss.end_time, 'HH24:MI') as end_time,
        (ss.local_date + ss.start_time) at time zone cfg.timezone as starts_at,
        (ss.local_date + ss.end_time) at time zone cfg.timezone as ends_at,
        ss.location,
        ss.teacher,
        ss.state,
        case
          when ss.state = 'cancelled' then 'cancelled'::public.attendance_state
          when blk.reason in ('sunday', 'festival', 'holiday', 'event') then 'holiday'::public.attendance_state
          else coalesce(ss.attendance_status, 'pending'::public.attendance_state)
        end as effective_status,
        (
          ss.state <> 'cancelled'
          and blk.reason is null
          and ss.attendance_status in ('present', 'absent')
          and not exists(
            select 1 from admin_sessions_raw a
            where a.local_date = ss.local_date
              and a.state <> 'cancelled'
              and a.starts_at < ((ss.local_date + ss.end_time) at time zone cfg.timezone)
              and ((ss.local_date + ss.start_time) at time zone cfg.timezone) < a.ends_at
          )
        ) as counted,
        (
          ss.state <> 'cancelled'
          and blk.reason is null
          and ss.local_date <= today_d
        ) as can_mark,
        blk.reason = 'exam' as exam_excluded,
        blk.reason as block_reason,
        ss.recorded_at,
        ''::text as branches,
        ''::text as lab_groups
      from public.student_sessions ss
      join public.student_subjects sub on sub.id = ss.student_subject_id
      cross join lateral (select attendx.student_date_blocked(uid, sem_no, ss.local_date) as reason) blk
      where ss.student_id = uid
        and ss.semester_no = sem_no
        and sub.active
        and not exists(
          select 1 from admin_sessions_raw a
          where a.local_date = ss.local_date
            and a.state <> 'cancelled'
            and a.starts_at < ((ss.local_date + ss.end_time) at time zone cfg.timezone)
            and ((ss.local_date + ss.start_time) at time zone cfg.timezone) < a.ends_at
        )
    ),
    combined_sessions as (
      select * from admin_sessions_raw
      union all
      select * from personal_sessions_raw
    ),
    counted_rows as (
      select * from combined_sessions where counted
    ),
    subject_totals as (
      select
        upper(trim(subject_code)) as subject_code,
        max(subject_name) as name,
        bool_or(locked) as locked,
        count(*) as total,
        count(*) filter(where effective_status = 'present') as attended,
        count(*) filter(where effective_status = 'absent') as missed
      from counted_rows
      group by upper(trim(subject_code))
    ),
    admin_subject_catalog as (
      select s.id, s.name, s.code, s.teaching_kind::text as teaching_kind, s.is_lab, 'admin'::text as source, true as locked
      from public.subjects s
      where s.active
        and (
          not exists(select 1 from public.subject_branches sb where sb.subject_id = s.id)
          or exists(select 1 from public.subject_branches sb where sb.subject_id = s.id and sb.branch_id = prof.branch_id)
        )
        and (
          official_term_id is null
          or not exists(select 1 from public.semester_subjects sm where sm.semester_id = official_term_id)
          or exists(select 1 from public.semester_subjects sm where sm.semester_id = official_term_id and sm.subject_id = s.id)
        )
    ),
    merged_subjects as (
      select a.id, a.name, a.code, a.teaching_kind, a.is_lab, a.source, a.locked,
        coalesce(st.total, 0) as total, coalesce(st.attended, 0) as attended, coalesce(st.missed, 0) as missed
      from admin_subject_catalog a
      left join subject_totals st on st.subject_code = upper(trim(a.code))
      union all
      select ss.id, ss.name, ss.code, ss.teaching_kind::text as teaching_kind,
        (ss.teaching_kind = 'lab') as is_lab, 'student'::text as source, false as locked,
        coalesce(st.total, 0) as total, coalesce(st.attended, 0) as attended, coalesce(st.missed, 0) as missed
      from public.student_subjects ss
      left join subject_totals st on st.subject_code = upper(trim(ss.code))
      where ss.student_id = uid and ss.semester_no = sem_no and ss.active
        and not exists(select 1 from admin_subject_catalog a where upper(trim(a.code)) = upper(trim(ss.code)))
    )
    select jsonb_build_object(
      'semester', sem_info,
      'semesters', coalesce((
        select jsonb_agg(attendx.student_effective_semester(uid, n) order by n)
        from generate_series(1, 10) n
      ), '[]'::jsonb),
      'summary', jsonb_build_object(
        'total', (select count(*) from counted_rows),
        'attended', (select count(*) from counted_rows where effective_status = 'present'),
        'missed', (select count(*) from counted_rows where effective_status = 'absent'),
        'threshold_bps', cfg.threshold_bps,
        'subjects', coalesce((select jsonb_agg(to_jsonb(ms) order by ms.locked desc, ms.name) from merged_subjects ms), '[]'::jsonb)
      ),
      'subjects', coalesce((select jsonb_agg(to_jsonb(ms) order by ms.locked desc, ms.name) from merged_subjects ms), '[]'::jsonb),
      'sessions', coalesce((
        select jsonb_agg(to_jsonb(cs) order by cs.local_date, cs.start_time, cs.id)
        from combined_sessions cs
        where cs.local_date between least(coalesce(sem_start, today_d - 180), today_d - 45) and today_d + 60
      ), '[]'::jsonb),
      'weekly_slots', coalesce((
        select jsonb_agg(
          to_jsonb(ws) || jsonb_build_object('subject_name', sub.name, 'subject_code', sub.code, 'locked', false, 'source', 'student')
          order by ws.weekday, ws.start_time
        )
        from public.student_weekly_slots ws
        join public.student_subjects sub on sub.id = ws.student_subject_id
        where ws.student_id = uid and ws.semester_no = sem_no and ws.active
      ), '[]'::jsonb),
      'official_holidays', coalesce((
        select jsonb_agg(to_jsonb(oh) order by oh.holiday_date)
        from public.official_holidays oh
        where oh.active
      ), '[]'::jsonb),
      'college_events', coalesce((
        select jsonb_agg(to_jsonb(e) || jsonb_build_object('locked', true, 'source', 'admin') order by e.event_date)
        from public.college_events e
        where e.event_date >= least(coalesce(sem_start, today_d - 180), today_d - 45) and attendx.has_event(e.id)
      ), '[]'::jsonb),
      'student_events', coalesce((
        select jsonb_agg(to_jsonb(se) || jsonb_build_object('locked', false, 'source', 'student') order by se.event_date)
        from public.student_events se
        where se.student_id = uid and se.semester_no = sem_no and se.active
      ), '[]'::jsonb),
      'admin_exams', coalesce((
        select jsonb_agg(
          to_jsonb(ep) || jsonb_build_object(
            'locked', true,
            'source', 'admin',
            'papers', coalesce((
              select jsonb_agg(
                to_jsonb(p) || jsonb_build_object('subject_name', s.name, 'subject_code', s.code)
                order by p.exam_date, p.starts_at nulls last
              )
              from public.exam_papers p join public.subjects s on s.id = p.subject_id
              where p.period_id = ep.id and attendx.exam_subject_visible(p.subject_id, p.branch_id, p.lab_group_id)
            ), '[]'::jsonb)
          ) order by ep.starts_on
        )
        from public.exam_periods ep
        where ep.active
          and (official_term_id is null or ep.semester_id is null or ep.semester_id = official_term_id)
      ), '[]'::jsonb),
      'student_exams', coalesce((
        select jsonb_agg(
          to_jsonb(sp) || jsonb_build_object(
            'locked', false,
            'source', 'student',
            'papers', coalesce((
              select jsonb_agg(to_jsonb(pp) order by pp.exam_date, pp.starts_at nulls last)
              from public.student_exam_papers pp where pp.period_id = sp.id
            ), '[]'::jsonb)
          ) order by sp.starts_on
        )
        from public.student_exam_periods sp
        where sp.student_id = uid and sp.semester_no = sem_no and sp.active
      ), '[]'::jsonb),
      'notifications', coalesce((
        select jsonb_agg(to_jsonb(n) order by n.created_at desc) from (
          select n.* from public.notifications n
          where n.student_id = uid and n.category in ('notice', 'timetable', 'registration')
          order by n.created_at desc limit 5
        ) n
      ), '[]'::jsonb),
      'unread', (
        select count(*) from public.notifications n
        where n.student_id = uid and n.category in ('notice', 'timetable', 'registration') and n.read_at is null
      ),
      'deletion_request', del_row
    )
  );
end $$;

revoke all on function public.student_workspace_overview(int, date) from public, anon, authenticated;
grant execute on function public.student_workspace_overview(int, date) to authenticated;

notify pgrst, 'reload schema';
commit;

begin;

create table public.contact_messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid references public.profiles,
  sender_name text not null check(length(trim(sender_name)) between 2 and 120),
  sender_contact text not null check(length(trim(sender_contact)) between 2 and 120),
  subject text not null check(length(trim(subject)) between 3 and 120),
  message text not null check(length(trim(message)) between 5 and 2000),
  status text not null default 'pending' check(status in ('pending','resolved')),
  admin_reply text check(admin_reply is null or length(trim(admin_reply)) <= 2000),
  resolved_by uuid references public.profiles,
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);
create index contact_messages_inbox on public.contact_messages(status, created_at desc);
create index contact_messages_sender on public.contact_messages(sender_id, created_at desc);

create table public.account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.profiles,
  reason text check(reason is null or length(trim(reason)) <= 1000),
  status text not null default 'pending' check(status in ('pending','approved','rejected','cancelled')),
  admin_note text check(admin_note is null or length(trim(admin_note)) <= 500),
  reviewed_by uuid references public.profiles,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index pending_account_deletion
  on public.account_deletion_requests(student_id)
  where status = 'pending';
create index account_deletion_inbox
  on public.account_deletion_requests(status, created_at desc);

do $$
declare item text;
begin
  foreach item in array array['contact_messages','account_deletion_requests'] loop
    execute format('alter table public.%I enable row level security', item);
    execute format('revoke all on public.%I from public,anon,authenticated', item);
    execute format('grant select on public.%I to authenticated', item);
    execute format('create policy admin_read on public.%I for select to authenticated using ((select public.is_admin()))', item);
    execute format('create trigger audit_row after insert or update or delete on public.%I for each row execute function attendx.audit()', item);
  end loop;
end $$;

create policy sender_own_contact on public.contact_messages
  for select to authenticated
  using (sender_id = (select auth.uid()));

create policy student_own_deletion on public.account_deletion_requests
  for select to authenticated
  using (student_id = (select auth.uid()));

create trigger signal_contact after insert or update or delete or truncate
  on public.contact_messages for each statement execute function attendx.signal_admin_inbox();

create trigger signal_deletion after insert or update or delete or truncate
  on public.account_deletion_requests for each statement execute function attendx.signal_admin_inbox();

create or replace function public.submit_contact_message(
  subject_text text,
  message_text text,
  contact_name text default null,
  contact_email text default null
) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  sender public.profiles;
  clean_name text;
  clean_contact text;
  clean_subject text := trim(coalesce(subject_text, ''));
  clean_message text := trim(coalesce(message_text, ''));
  period_start timestamptz;
  bucket_digest text;
  attempts_count int;
  msg_id uuid;
begin
  if length(clean_subject) not between 3 and 120 then
    raise exception 'Enter a subject between 3 and 120 characters';
  end if;
  if length(clean_message) not between 5 and 2000 then
    raise exception 'Enter a message between 5 and 2000 characters';
  end if;

  if uid is not null then
    select * into sender from public.profiles where id = uid;
    if not found then
      raise exception 'Your profile could not be found';
    end if;
    if (select count(*) from public.contact_messages where sender_id = uid and status = 'pending') >= 5 then
      raise exception 'You already have 5 open support messages awaiting a reply';
    end if;
    clean_name := sender.full_name;
    clean_contact := coalesce(nullif(trim(sender.enrollment), ''), sender.email);
  else
    clean_name := trim(coalesce(contact_name, ''));
    clean_contact := trim(coalesce(contact_email, ''));
    if length(clean_name) not between 2 and 120 then
      raise exception 'Enter your name (2–120 characters)';
    end if;
    if length(clean_contact) not between 3 and 120 then
      raise exception 'Enter a valid college ID or email so support can reach you';
    end if;
    bucket_digest := encode(sha256(convert_to(lower(clean_contact), 'UTF8')), 'hex');
    period_start := date_bin(interval '15 minutes', clock_timestamp(), '2026-01-01 00:00:00+00');
    insert into attendx.auth_attempts(action, bucket_key, bucket)
    values('contact', bucket_digest, period_start)
    on conflict(action, bucket_key, bucket) do update
      set attempts = least(attendx.auth_attempts.attempts + 1, 1000)
    returning attempts into attempts_count;
    if attempts_count > 5 then
      raise exception 'Too many messages sent recently. Please wait a few minutes before sending another.';
    end if;
  end if;

  insert into public.contact_messages(sender_id, sender_name, sender_contact, subject, message)
  values(uid, clean_name, clean_contact, clean_subject, clean_message)
  returning id into msg_id;

  insert into public.notifications(student_id, category, title, body)
  select a.id, 'student_support', 'New message: ' || clean_subject, clean_name || ' · ' || clean_contact
  from public.profiles a
  where a.role = 'super_admin' and a.status = 'approved';

  return msg_id;
end $$;

create or replace function public.admin_reply_contact_message(
  message_key uuid,
  reply_text text default null,
  close_flag boolean default true
) returns void
language plpgsql security definer set search_path='' as $$
declare
  item public.contact_messages;
  clean_reply text := nullif(trim(coalesce(reply_text, '')), '');
begin
  perform attendx.require_admin();
  if clean_reply is not null and length(clean_reply) > 2000 then
    raise exception 'Reply cannot exceed 2000 characters';
  end if;
  select * into item from public.contact_messages where id = message_key for update;
  if not found then
    raise exception 'Contact message not found';
  end if;

  update public.contact_messages
  set admin_reply = coalesce(clean_reply, admin_reply),
      status = case when close_flag then 'resolved' else 'pending' end,
      resolved_by = case when close_flag or clean_reply is not null then auth.uid() else resolved_by end,
      resolved_at = case when close_flag or clean_reply is not null then now() else resolved_at end
  where id = message_key;

  if item.sender_id is not null and (clean_reply is not null or close_flag) then
    insert into public.notifications(student_id, category, title, body)
    values(
      item.sender_id,
      'student_support',
      'Reply from Admin: ' || item.subject,
      coalesce(clean_reply, 'Your support message has been marked resolved.')
    );
  end if;
end $$;

create or replace function public.request_account_deletion(reason_text text default null)
returns uuid
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  student_row public.profiles;
  clean_reason text := nullif(trim(coalesce(reason_text, '')), '');
  req_id uuid;
begin
  if uid is null then
    raise exception 'Sign in first to request account deletion' using errcode = '42501';
  end if;
  select * into student_row from public.profiles where id = uid;
  if not found then
    raise exception 'Profile not found';
  end if;
  if student_row.role <> 'student' then
    raise exception 'Super admin owner accounts cannot be self-deleted';
  end if;
  if clean_reason is not null and length(clean_reason) > 1000 then
    raise exception 'Reason cannot exceed 1000 characters';
  end if;
  if exists(select 1 from public.account_deletion_requests where student_id = uid and status = 'pending') then
    raise exception 'You already have a pending account deletion request';
  end if;

  insert into public.account_deletion_requests(student_id, reason)
  values(uid, clean_reason)
  returning id into req_id;

  insert into public.notifications(student_id, category, title, body)
  select a.id, 'student_support', 'Account deletion requested',
    student_row.full_name || coalesce(' · ' || student_row.enrollment, '')
  from public.profiles a
  where a.role = 'super_admin' and a.status = 'approved';

  return req_id;
end $$;

create or replace function public.cancel_account_deletion()
returns void
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'Sign in required' using errcode = '42501';
  end if;
  update public.account_deletion_requests
  set status = 'cancelled',
      reviewed_at = now()
  where student_id = uid and status = 'pending';
  if not found then
    raise exception 'No pending deletion request to withdraw';
  end if;
end $$;

create or replace function public.admin_review_deletion(
  request_key uuid,
  approved_flag boolean,
  note_text text default null
) returns void
language plpgsql security definer set search_path='' as $$
declare
  item public.account_deletion_requests;
  clean_note text := nullif(trim(coalesce(note_text, '')), '');
begin
  perform attendx.require_admin();
  if clean_note is not null and length(clean_note) > 500 then
    raise exception 'Note cannot exceed 500 characters';
  end if;

  select * into item
  from public.account_deletion_requests
  where id = request_key and status = 'pending'
  for update;
  if not found then
    raise exception 'Pending deletion request not found';
  end if;

  if approved_flag then
    update public.account_deletion_requests
    set status = 'approved',
        admin_note = clean_note,
        reviewed_by = auth.uid(),
        reviewed_at = now()
    where id = request_key;

    update auth.users
    set banned_until = '2099-01-01 00:00:00+00',
        updated_at = now()
    where id = item.student_id;

    update public.profiles
    set full_name = 'Deleted Student',
        email = 'deleted-' || replace(item.student_id::text, '-', '') || '@deleted.local',
        status = 'rejected',
        maintenance_archived = true,
        updated_at = now()
    where id = item.student_id and role = 'student';

    delete from public.push_devices where student_id = item.student_id;

    update public.student_support_requests
    set status = 'declined',
        resolved_at = now()
    where student_id = item.student_id and status = 'pending';

    update public.attendance_correction_requests
    set status = 'declined',
        reviewed_at = now()
    where student_id = item.student_id and status = 'pending';

    insert into public.admin_audit_logs(actor, action, entity, record_key, after_data)
    values(
      auth.uid(),
      'account_deleted',
      'profiles',
      item.student_id::text,
      jsonb_build_object('request_id', item.id, 'note', clean_note)
    );
  else
    update public.account_deletion_requests
    set status = 'rejected',
        admin_note = clean_note,
        reviewed_by = auth.uid(),
        reviewed_at = now()
    where id = request_key;

    insert into public.notifications(student_id, category, title, body)
    values(
      item.student_id,
      'student_support',
      'Account deletion request declined',
      coalesce(clean_note, 'Your administrator reviewed and declined your deletion request.')
    );
  end if;
end $$;

create or replace function public.admin_approval_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform attendx.require_admin();
  return jsonb_build_object(
    'pending', (select count(*) from public.registration_requests where status = 'pending'),
    'corrections', (select count(*) from public.attendance_correction_requests where status = 'pending'),
    'support', (select count(*) from public.student_support_requests where status = 'pending'),
    'password', (select count(*) from public.student_support_requests where status = 'pending' and kind = 'password'),
    'placement', (select count(*) from public.student_support_requests where status = 'pending' and kind = 'placement'),
    'contact', (select count(*) from public.contact_messages where status = 'pending'),
    'deletions', (select count(*) from public.account_deletion_requests where status = 'pending'),
    'recent', coalesce((
      select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
        select p.full_name, p.enrollment, r.created_at, b.name branch, g.name lab_group
        from public.registration_requests r
        join public.profiles p on p.id = r.student_id
        join public.branches b on b.id = p.branch_id
        join public.lab_groups g on g.id = p.lab_group_id
        where r.status = 'pending'
        order by r.created_at desc
        limit 6
      ) q
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.admin_support_dashboard()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform attendx.require_admin();
  return jsonb_build_object(
    'attendance', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select r.id, r.status, r.created_at, r.reviewed_at, r.reason, r.desired_status, r.recorded_status,
          attendx.projected_status(s.state, roster.exclusion,
            case when not attendx.exam_attendance_paused(s.local_date, s.count_during_exam) then a.status end) current_status,
          attendx.exam_attendance_paused(s.local_date, s.count_during_exam) exam_paused,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          b.name class_branch, g.name class_group, sub.name subject_name, sub.code subject_code,
          s.local_date, s.starts_at, s.ends_at, s.kind, s.location, s.teacher, s.attendance_credit_at,
          component.name component_name, term.title semester_title, term.closed_at semester_closed_at
        from public.attendance_correction_requests r
        join public.session_roster roster on (roster.session_id, roster.student_id) = (r.session_id, r.student_id)
        join public.profiles p on p.id = r.student_id
        join public.class_sessions s on s.id = r.session_id
        join public.subjects sub on sub.id = s.subject_id
        join public.branches b on b.id = roster.branch_id
        join public.lab_groups g on g.id = roster.lab_group_id
        left join public.lab_components component on component.id = s.component_id
        left join public.semesters term on term.id = s.semester_id
        left join public.attendance a on (a.session_id, a.student_id) = (r.session_id, r.student_id)
        order by (r.status = 'pending') desc, r.created_at desc, r.id limit 200
      ) q
    ),
    'support', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select r.id, r.student_id, r.kind, r.status, r.created_at, r.resolved_at,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          b.name current_branch, g.name current_group, rb.name requested_branch, rg.name requested_group
        from public.student_support_requests r
        join public.profiles p on p.id = r.student_id
        left join public.branches b on b.id = p.branch_id
        left join public.lab_groups g on g.id = p.lab_group_id
        left join public.branches rb on rb.id = r.requested_branch
        left join public.lab_groups rg on rg.id = r.requested_group
        order by (r.status = 'pending') desc, r.created_at desc, r.id limit 200
      ) q
    ),
    'contact', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select m.id, m.sender_id, m.sender_name, m.sender_contact, m.subject, m.message,
          m.status, m.admin_reply, m.resolved_at, m.created_at,
          p.enrollment college_id, p.status account_status, b.name branch_name, g.name group_name
        from public.contact_messages m
        left join public.profiles p on p.id = m.sender_id
        left join public.branches b on b.id = p.branch_id
        left join public.lab_groups g on g.id = p.lab_group_id
        order by (m.status = 'pending') desc, m.created_at desc, m.id limit 200
      ) q
    ),
    'deletions', (
      select coalesce(jsonb_agg(to_jsonb(q) order by (q.status = 'pending') desc, q.created_at desc, q.id), '[]'::jsonb)
      from (
        select d.id, d.student_id, d.reason, d.status, d.admin_note, d.reviewed_at, d.created_at,
          p.full_name student_name, p.enrollment college_id, p.status account_status,
          p.maintenance_archived, b.name branch_name, g.name group_name
        from public.account_deletion_requests d
        join public.profiles p on p.id = d.student_id
        left join public.branches b on b.id = p.branch_id
        left join public.lab_groups g on g.id = p.lab_group_id
        order by (d.status = 'pending') desc, d.created_at desc, d.id limit 200
      ) q
    )
  );
end $$;

revoke all on function public.submit_contact_message(text, text, text, text) from public, anon, authenticated;
grant execute on function public.submit_contact_message(text, text, text, text) to anon, authenticated;

revoke all on function public.admin_reply_contact_message(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.admin_reply_contact_message(uuid, text, boolean) to authenticated;

revoke all on function public.request_account_deletion(text) from public, anon, authenticated;
grant execute on function public.request_account_deletion(text) to authenticated;

revoke all on function public.cancel_account_deletion() from public, anon, authenticated;
grant execute on function public.cancel_account_deletion() to authenticated;

revoke all on function public.admin_review_deletion(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.admin_review_deletion(uuid, boolean, text) to authenticated;

revoke all on function public.admin_approval_queue() from public, anon, authenticated;
grant execute on function public.admin_approval_queue() to authenticated;

revoke all on function public.admin_support_dashboard() from public, anon, authenticated;
grant execute on function public.admin_support_dashboard() to authenticated;

notify pgrst, 'reload schema';
commit;

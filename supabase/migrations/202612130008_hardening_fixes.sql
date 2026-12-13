begin;

-- Restrict short-window auth cleanup so 24-hour deletion rate-limit buckets are never pruned early.
create or replace function public.allow_student_auth(action_name text, digest_key text)
returns boolean language plpgsql security definer set search_path='' as $$
declare period_start timestamptz; attempts_count int; maximum int;
begin
  if action_name not in ('login','register','login_id') or digest_key !~ '^[a-f0-9]{64}$' then return false; end if;
  maximum := case action_name when 'register' then 20 when 'login_id' then 20 else 90 end;
  period_start := date_bin(interval '15 minutes', clock_timestamp(), '2026-01-01 00:00:00+00');
  insert into attendx.auth_attempts(action, bucket_key, bucket) values(action_name, digest_key, period_start)
  on conflict(action, bucket_key, bucket) do update
    set attempts = least(attendx.auth_attempts.attempts + 1, 1000)
  returning attempts into attempts_count;
  if attempts_count = 1 and random() < 0.02 then
    delete from attendx.auth_attempts
    where action in ('login', 'register', 'login_id')
      and bucket < period_start - interval '1 hour';
  end if;
  return attempts_count <= maximum;
end $$;

-- Reject deletion requests from accounts that are already archived/deleted.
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
  if student_row.maintenance_archived then
    raise exception 'This account has already been deleted or archived';
  end if;
  if clean_reason is not null and length(clean_reason) > 1000 then
    raise exception 'Reason cannot exceed 1000 characters';
  end if;
  if exists(select 1 from public.account_deletion_requests where student_id = uid and status = 'pending') then
    raise exception 'You already have a pending account deletion request';
  end if;
  perform attendx.check_rate_limit(
    'deletion',
    uid::text,
    interval '24 hours',
    3,
    'Too many account deletion requests. Try again tomorrow.'
  );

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

-- Acquire schedule lock, remove future unopened roster entries on approval,
-- and send decline notifications with category='notice' so students receive them.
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
  perform attendx.schedule_lock();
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

    delete from public.session_roster r
    using public.class_sessions s
    where r.student_id = item.student_id
      and r.session_id = s.id
      and s.state = 'scheduled'
      and s.local_date > attendx.college_day();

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
      'notice',
      'Account deletion request declined',
      coalesce(clean_note, 'Your administrator reviewed and declined your deletion request.')
    );
  end if;
end $$;

revoke all on function public.allow_student_auth(text, text) from public, anon, authenticated;
grant execute on function public.allow_student_auth(text, text) to service_role;

revoke all on function public.request_account_deletion(text) from public, anon, authenticated;
grant execute on function public.request_account_deletion(text) to authenticated;

revoke all on function public.admin_review_deletion(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.admin_review_deletion(uuid, boolean, text) to authenticated;

notify pgrst, 'reload schema';
commit;

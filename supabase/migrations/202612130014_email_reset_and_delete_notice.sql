begin;

-- 1. Allow real student emails in registration reservations so students can receive password reset links.
do $$
declare cname text;
begin
  for cname in
    select c.conname
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where n.nspname = 'attendx'
      and t.relname = 'student_registration_reservations'
      and c.contype = 'c'
  loop
    execute format('alter table attendx.student_registration_reservations drop constraint %I', cname);
  end loop;
end $$;

alter table attendx.student_registration_reservations
  add constraint student_registration_reservations_email_check
  check(length(trim(email)) between 5 and 254 and email ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$');

create or replace function public.reserve_student_registration(registration_email text)
returns void language plpgsql security definer set search_path='' as $$
declare clean_email text := lower(trim(coalesce(registration_email, '')));
begin
  delete from attendx.student_registration_reservations where expires_at <= now();
  insert into attendx.student_registration_reservations(email, expires_at)
  values(clean_email, now() + interval '5 minutes')
  on conflict(email) do update set expires_at = excluded.expires_at;
end $$;

create or replace function attendx.prepare_student_auth() returns trigger
language plpgsql security definer set search_path='' as $$
declare reserved boolean := false;
begin
  delete from attendx.student_registration_reservations
  where email = lower(coalesce(new.email, '')) and expires_at > now();
  reserved := found;

  if reserved or coalesce(new.raw_app_meta_data->>'attendx_student', 'false') = 'true' then
    if new.email is null or new.email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
      raise exception 'Enter a valid student email address';
    end if;
    new.raw_app_meta_data := coalesce(new.raw_app_meta_data, '{}') || '{"attendx_student":true}'::jsonb;
    new.banned_until := '2099-01-01 00:00:00+00';
  elsif new.email ~ '^student-[0-9a-f]{32}@id\.attendx\.invalid$'
     or coalesce(new.raw_user_meta_data, '{}') ? 'enrollment' then
    raise exception 'Submit student registrations through AttendX';
  end if;
  return new;
end $$;

-- 2. Allow students to delete their own notices (swipe-to-delete).
create or replace function public.delete_notification(notification_key uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in to delete notices' using errcode = '42501';
  end if;
  delete from public.notifications
  where id = notification_key and student_id = auth.uid();
end $$;

revoke all on function public.delete_notification(uuid) from public, anon, authenticated;
grant execute on function public.delete_notification(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;

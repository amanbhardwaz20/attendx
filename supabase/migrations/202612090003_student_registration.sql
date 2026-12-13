begin;

-- Supabase Auth sets admin-supplied app metadata after its initial insert.
-- Reserve an unguessable identity so the insert can securely recognize it.
create table attendx.student_registration_reservations (
 email text primary key check(email ~ '^student-[0-9a-f]{32}@id\.attendx\.invalid$'),
 expires_at timestamptz not null default (now()+interval '5 minutes')
);
revoke all on attendx.student_registration_reservations from public,anon,authenticated;
create index student_registration_reservations_expiry
 on attendx.student_registration_reservations(expires_at);

create function public.reserve_student_registration(registration_email text)
returns void language plpgsql security definer set search_path='' as $$
begin
 delete from attendx.student_registration_reservations where expires_at<=now();
 insert into attendx.student_registration_reservations(email) values(registration_email);
end $$;
revoke all on function public.reserve_student_registration(text) from public,anon,authenticated;
grant execute on function public.reserve_student_registration(text) to service_role;

create or replace function attendx.prepare_student_auth() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.email ~ '^student-[0-9a-f]{32}@id\.attendx\.invalid$' then
  delete from attendx.student_registration_reservations
  where email=new.email and expires_at>now();
  if not found and coalesce(new.raw_app_meta_data->>'attendx_student','false')<>'true'
  then raise exception 'Submit student registrations through AttendX'; end if;
  new.raw_app_meta_data := coalesce(new.raw_app_meta_data,'{}') || '{"attendx_student":true}'::jsonb;
  new.banned_until := '2099-01-01 00:00:00+00';
 elsif coalesce(new.raw_app_meta_data->>'attendx_student','false')='true' then
  raise exception 'Invalid internal student identity';
 elsif coalesce(new.raw_user_meta_data,'{}') ? 'enrollment' then
  raise exception 'Submit student registrations through AttendX';
 end if;
 return new;
end $$;

notify pgrst, 'reload schema';
commit;

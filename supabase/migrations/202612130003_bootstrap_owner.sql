begin;
do $$
declare
  owner_key uuid;
begin
  select id into owner_key
  from auth.users
  where lower(email) = 'attendxapk@gmail.com'
    and email_confirmed_at is not null
  limit 1;

  if owner_key is not null then
    perform pg_advisory_xact_lock(874623, 1);
    insert into public.profiles(id, full_name, email, role, status)
    select id, 'Sangam', email, 'super_admin', 'approved'
    from auth.users
    where id = owner_key
    on conflict(id) do update
      set role = 'super_admin',
          status = 'approved';
  end if;
end $$;
commit;

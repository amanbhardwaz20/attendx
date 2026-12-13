-- Set the verified Supabase Auth UUID with psql -v owner_id=... -f scripts/bootstrap-admin.sql.
\set ON_ERROR_STOP on
begin;
select set_config('attendx.owner_uuid', :'owner_id', true);
do $$
declare owner_key uuid:=current_setting('attendx.owner_uuid')::uuid;
begin
 perform pg_advisory_xact_lock(874623,1);
 if not exists(select 1 from auth.users where id=owner_key and email_confirmed_at is not null)
 then raise exception 'Create and verify the owner account in Supabase Auth first'; end if;
 if exists(select 1 from public.profiles where role='super_admin' and id<>owner_key)
 then raise exception 'A different super admin already exists'; end if;
 if exists(select 1 from public.profiles where id=owner_key and role='student')
 then raise exception 'Use a dedicated owner account created without student metadata'; end if;
 insert into public.profiles(id,full_name,email,role,status)
 select id,'Sangam',email,'super_admin','approved' from auth.users where id=owner_key
 on conflict(id) do nothing;
end $$;
commit;

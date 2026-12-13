begin;

-- Once an administrator verifies an authenticator, every privileged RPC and
-- administrator RLS policy using is_admin requires a second-factor session.
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles
  where id=auth.uid() and role='super_admin' and status='approved')
 and (
  coalesce(auth.jwt()->>'aal' = 'aal2', false)
  or not exists(select 1 from auth.mfa_factors where user_id=auth.uid() and status='verified')
 )
$$;

create table public.admin_inbox_signal (
 id boolean primary key default true check(id),
 changed_at timestamptz not null default clock_timestamp()
);
insert into public.admin_inbox_signal default values;
alter table public.admin_inbox_signal enable row level security;
revoke all on public.admin_inbox_signal from public,anon,authenticated;
grant select on public.admin_inbox_signal to authenticated;
create policy admin_only on public.admin_inbox_signal for select to authenticated
 using ((select public.is_admin()));
alter publication supabase_realtime add table public.admin_inbox_signal;

create function attendx.signal_admin_inbox() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 update public.admin_inbox_signal set changed_at=clock_timestamp() where id;
 return null;
end $$;
revoke all on function attendx.signal_admin_inbox() from public,anon,authenticated;

create trigger signal_registration after insert or update or delete or truncate
 on public.registration_requests for each statement execute function attendx.signal_admin_inbox();
create trigger signal_support after insert or update or delete or truncate
 on public.student_support_requests for each statement execute function attendx.signal_admin_inbox();
create trigger signal_correction after insert or update or delete or truncate
 on public.attendance_correction_requests for each statement execute function attendx.signal_admin_inbox();

create or replace function public.admin_approval_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform attendx.require_admin();
 return jsonb_build_object(
  'pending',(select count(*) from public.registration_requests where status='pending'),
  'corrections',(select count(*) from public.attendance_correction_requests where status='pending'),
  'support',(select count(*) from public.student_support_requests where status='pending'),
  'password',(select count(*) from public.student_support_requests where status='pending' and kind='password'),
  'placement',(select count(*) from public.student_support_requests where status='pending' and kind='placement'),
  'recent',coalesce((select jsonb_agg(to_jsonb(q) order by q.created_at desc) from (
   select p.full_name,p.enrollment,r.created_at,b.name branch,g.name lab_group
   from public.registration_requests r join public.profiles p on p.id=r.student_id
   join public.branches b on b.id=p.branch_id join public.lab_groups g on g.id=p.lab_group_id
   where r.status='pending' order by r.created_at desc limit 6
  ) q),'[]'::jsonb));
end $$;

notify pgrst, 'reload schema';
commit;

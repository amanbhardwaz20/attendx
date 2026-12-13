begin;

-- Direct self-service student password reset lookup (rate-limited, service_role only).
create or replace function public.student_direct_password_reset_target(college_id text)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  clean_id text := upper(trim(coalesce(college_id, '')));
  student_key uuid;
begin
  perform attendx.check_rate_limit(
    'pwd_reset',
    clean_id,
    interval '15 minutes',
    3,
    'Too many reset requests for this ID. Wait a few minutes.'
  );
  select id into student_key
  from public.profiles
  where enrollment = clean_id
    and role = 'student'
    and status = 'approved'
    and not maintenance_archived;
  return student_key;
end $$;

revoke all on function public.student_direct_password_reset_target(text) from public, anon, authenticated;
grant execute on function public.student_direct_password_reset_target(text) to service_role;

notify pgrst, 'reload schema';
commit;

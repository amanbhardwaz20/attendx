begin;
do $$
begin
  -- Schedule automated weekly timetable generation on hosted Supabase instances that enable pg_cron.
  if to_regprocedure('cron.schedule(text,text,text)') is null
     and exists(select 1 from pg_available_extensions where name = 'pg_cron') then
    execute 'create extension if not exists pg_cron with schema pg_catalog';
  end if;
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule(
      'attendx-weekly-timetable',
      '35 18 * * *',
      'select attendx.maintain_weekly_schedule()'
    );
  end if;
  perform attendx.maintain_weekly_schedule();
end $$;
commit;

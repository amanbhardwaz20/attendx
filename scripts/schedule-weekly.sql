begin;
create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('attendx-weekly-timetable','35 18 * * *',$$select attendx.maintain_weekly_schedule();$$);
select attendx.maintain_weekly_schedule();
commit;

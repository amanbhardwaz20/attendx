\set ON_ERROR_STOP on
-- Enable pg_cron and pg_net and add these Vault entries before applying:
--  attendx_project_url: HTTPS Supabase project origin
--  attendx_push_dispatch_secret: same value as Edge PUSH_DISPATCH_SECRET
begin;
do $$
begin
 if not exists(select 1 from vault.decrypted_secrets where name='attendx_project_url' and decrypted_secret like 'https://%')
 or not exists(select 1 from vault.decrypted_secrets where name='attendx_push_dispatch_secret' and length(decrypted_secret)>=32)
 then raise exception 'Set the project URL and a dispatch secret of at least 32 characters in Vault'; end if;
end $$;
select cron.schedule(
 'attendx-push-dispatch','* * * * *',
 $task$
 select net.http_post(
  url := (select rtrim(decrypted_secret,'/') from vault.decrypted_secrets where name='attendx_project_url') || '/functions/v1/push-dispatch',
  headers := jsonb_build_object('Content-Type','application/json','x-attendx-dispatch-key',
    (select decrypted_secret from vault.decrypted_secrets where name='attendx_push_dispatch_secret')),
  body := '{}'::jsonb,
  timeout_milliseconds := 55000
 )
 $task$
);
commit;

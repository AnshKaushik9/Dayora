-- Asks the function dayora-sign-in-notice to send what is due. It does nothing
-- until the address and the key of that function are in the Vault, under the names
-- dayora_notice_url and dayora_notice_key. Neither belongs in this repository.
create extension if not exists pg_net with schema extensions;

create function dayora_internal.deliver_sign_in_notices()
returns void language plpgsql security definer set search_path = '' as $$
declare
    address text;
    key text;
begin
    delete from cron.job_run_details d using cron.job j
    where j.jobid = d.jobid and j.jobname = 'dayora-sign-in-notices'
      and d.end_time < statement_timestamp() - interval '1 day';
    if not exists (select 1 from dayora_internal.due_sign_in_notices()) then return; end if;
    select decrypted_secret into address from vault.decrypted_secrets where name = 'dayora_notice_url';
    select decrypted_secret into key from vault.decrypted_secrets where name = 'dayora_notice_key';
    if address is null or key is null then return; end if;
    perform net.http_post(
        url := address, body := '{}'::jsonb, timeout_milliseconds := 60000,
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || key)
    );
end;
$$;
revoke execute on function dayora_internal.deliver_sign_in_notices()
    from public, anon, authenticated, service_role;

-- Scheduling the same name again replaces the job.
select cron.schedule('dayora-sign-in-notices', '* * * * *',
    'select dayora_internal.deliver_sign_in_notices()');

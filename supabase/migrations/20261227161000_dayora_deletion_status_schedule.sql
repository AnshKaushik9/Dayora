-- Forgets a finished account deletion once its status can no longer be asked for.
-- The row still names the deleted account. The function for this exists since
-- 20261220091713, but nothing has called it so far.
grant create on schema dayora_internal to dayora_worker;

create function dayora_internal.prune_due_deletion_status()
returns integer language sql security definer set search_path = '' as $$
    select dayora_api.prune_deletion_status(1000)
$$;

alter function dayora_internal.prune_due_deletion_status() owner to dayora_worker;
revoke execute on function dayora_internal.prune_due_deletion_status()
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.prune_due_deletion_status() to postgres;
revoke create on schema dayora_internal from dayora_worker;

-- Scheduling the same name again replaces the job.
select cron.schedule('dayora-prune-deletion-status', '7 3 * * *',
    'select dayora_internal.prune_due_deletion_status()');

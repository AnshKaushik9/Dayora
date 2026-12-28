-- Permanently deletes notes 30 days after they were moved to Deleted.
-- notes.purge_after already holds that moment; this only runs the existing,
-- account-locked purge on a schedule.
create extension if not exists pg_cron with schema pg_catalog;

grant create on schema dayora_internal to dayora_worker;
grant usage on schema dayora_api to dayora_worker;

create function dayora_internal.purge_due_trash(p_batches integer default 200)
returns integer language plpgsql security definer set search_path = '' as $$
declare
    target uuid;
    removed integer := 0;
begin
    if p_batches is null or p_batches not between 1 and 1000 then
        raise exception 'invalid purge batch' using errcode='22023';
    end if;
    -- One batch for each account and run. The next run continues, oldest first.
    for target in
        select n.account_id from dayora_domain.notes n
        join dayora_internal.account_sync_heads h using (account_id)
        where n.purge_after <= clock_timestamp() and h.status = 'active'
        group by n.account_id order by min(n.purge_after), n.account_id
        limit p_batches
    loop
        begin
            removed := removed + dayora_api.purge_expired_trash(target, 100);
        exception when others then
            -- One account must not keep the others from being cleaned.
            raise warning 'dayora trash purge skipped one account: %', sqlstate;
        end;
    end loop;
    return removed;
end;
$$;

alter function dayora_internal.purge_due_trash(integer) owner to dayora_worker;
revoke execute on function dayora_internal.purge_due_trash(integer)
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.purge_due_trash(integer) to postgres;
revoke create on schema dayora_internal from dayora_worker;

-- Scheduling the same name again replaces the job.
select cron.schedule('dayora-purge-trash', '*/15 * * * *',
    'select dayora_internal.purge_due_trash()');

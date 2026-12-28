-- Publish one committed change group for a maintenance batch.
create or replace function dayora_api.purge_expired_trash(p_account uuid,p_limit integer default 20)
returns integer language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    target uuid;
    now_at timestamptz;
    removed integer := 0;
    affected jsonb := '[]'::jsonb;
begin
    if p_limit is null or p_limit not between 1 and 100 then
        raise exception 'invalid purge batch' using errcode='22023';
    end if;
    select * into h from dayora_internal.account_sync_heads
    where account_id=p_account and status='active' for update;
    if not found then return 0; end if;
    now_at := clock_timestamp();
    for target in select note_id from dayora_domain.notes
        where account_id=p_account and purge_after<=now_at
        order by purge_after,note_id limit p_limit
    loop
        perform dayora_internal.purge_note(p_account,target,h.head+1,now_at);
        affected := affected || jsonb_build_array(jsonb_build_object('kind','note','id',target));
        removed := removed+1;
    end loop;
    if removed>0 then
        perform dayora_internal.emit(p_account,affected,now_at);
    end if;
    return removed;
end;
$$;


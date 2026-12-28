create function dayora_internal.auth_user_exists(p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
    select exists (select 1 from auth.users where id=p_account)
$$;
alter function dayora_internal.auth_user_exists(uuid) owner to dayora_gate;
revoke execute on function dayora_internal.auth_user_exists(uuid) from public,anon,authenticated,service_role;
grant execute on function dayora_internal.auth_user_exists(uuid) to dayora_worker;

create function dayora_api.purge_expired_trash(p_account uuid,p_limit integer default 20)
returns integer language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    target uuid;
    now_at timestamptz;
    removed integer := 0;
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
        h.head := dayora_internal.emit(p_account,
            jsonb_build_array(jsonb_build_object('kind','note','id',target)),now_at);
        removed := removed+1;
    end loop;
    return removed;
end;
$$;

create function dayora_internal.sync_retention()
returns interval language sql immutable set search_path = '' as $$
    select interval '2160 hours'
$$;
revoke execute on function dayora_internal.sync_retention() from public,anon,authenticated,service_role;
grant execute on function dayora_internal.sync_retention() to dayora_worker;

create function dayora_api.compact_sync(p_account uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    cutoff timestamptz;
    new_floor bigint;
    receipts uuid[];
begin
    select * into h from dayora_internal.account_sync_heads
        where account_id=p_account and status='active' for update;
    if not found then return '{"status":"unavailable"}'; end if;
    cutoff := clock_timestamp()-dayora_internal.sync_retention();
    -- Compact only a contiguous prefix that is older than the retention window.
    select coalesce(min(change_seq)-1,h.head) into new_floor
    from dayora_internal.sync_changes where account_id=p_account and recorded_at>=cutoff;
    new_floor := least(new_floor,h.low_watermark+1000);
    select array(select op_id from dayora_internal.sync_receipts
        where account_id=p_account and created_at<cutoff order by created_at,op_id limit 1000)
    into receipts;

    if new_floor>h.low_watermark or cardinality(receipts)>0 then
        update dayora_internal.account_sync_heads set low_watermark=new_floor,epoch=epoch+1,
            updated_at=clock_timestamp() where account_id=p_account returning * into h;
        delete from dayora_internal.sync_receipts where account_id=p_account and op_id=any(receipts);
        delete from dayora_internal.sync_changes where account_id=p_account and change_seq<=new_floor;
        delete from dayora_domain.checklist_items item using dayora_internal.retired_entities retired
        where item.account_id=p_account and item.removed_at is not null and retired.account_id=p_account
          and retired.entity_type='item' and retired.entity_id=item.item_id and retired.change_seq<=new_floor;
        delete from dayora_domain.labels label using dayora_internal.retired_entities retired
        where label.account_id=p_account and label.removed_at is not null and retired.account_id=p_account
          and retired.entity_type='label' and retired.entity_id=label.label_id and retired.change_seq<=new_floor;
    end if;
    return jsonb_build_object('status','accepted','epoch',h.epoch::text,'floor',h.low_watermark::text);
end;
$$;

-- Only a trusted future worker may enter this function after successful recent Auth and confirmation.
create function dayora_api.deletion_begin(p_account uuid,p_request uuid,p_capability text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    j dayora_internal.account_deletion_jobs;
    h dayora_internal.account_sync_heads;
    now_at timestamptz := clock_timestamp();
    digest bytea;
begin
    if p_account is null or p_request is null or p_capability is null
       or p_capability !~ '^[A-Za-z0-9_-]{43,128}$' then
        return '{"status":"rejected"}';
    end if;
    digest := sha256(convert_to(p_capability,'UTF8'));
    select * into h from dayora_internal.account_sync_heads where account_id=p_account for update;
    select * into j from dayora_internal.account_deletion_jobs
        where account_id=p_account and request_id=p_request for update;
    if found then
        if j.status_capability_digest=digest and j.capability_expires_at>now_at then
            return jsonb_build_object('status',j.status,'revision',j.revision::text);
        end if;
        return '{"status":"unavailable"}';
    end if;
    if h.status is distinct from 'active' then return '{"status":"unavailable"}'; end if;
    update dayora_internal.account_sync_heads set status='deleting',updated_at=now_at
        where account_id=p_account;
    perform dayora_internal.emit(p_account,'[{"kind":"account_fenced"}]'::jsonb,now_at);
    insert into dayora_internal.account_deletion_jobs(
        account_id,request_id,status,status_capability_digest,capability_expires_at)
    values(p_account,p_request,'fenced',digest,now_at+interval '168 hours');
    return '{"status":"fenced","revision":"1"}';
end;
$$;

create function dayora_api.deletion_clear(p_account uuid,p_request uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    j dayora_internal.account_deletion_jobs;
begin
    select * into h from dayora_internal.account_sync_heads where account_id=p_account for update;
    select * into j from dayora_internal.account_deletion_jobs
        where account_id=p_account and request_id=p_request for update;
    if not found then return '{"status":"unavailable"}'; end if;
    if j.status='fenced' then
        if h.status is distinct from 'deleting' then
            return '{"status":"unavailable"}';
        end if;
        delete from dayora_domain.notes where account_id=p_account;
        delete from dayora_domain.labels where account_id=p_account;
        delete from dayora_domain.profiles where account_id=p_account;
        delete from dayora_domain.user_preferences where account_id=p_account;
        delete from dayora_internal.sync_receipts where account_id=p_account;
        delete from dayora_internal.sync_changes where account_id=p_account;
        delete from dayora_internal.retired_entities where account_id=p_account;
        update dayora_internal.account_deletion_jobs
        set status='data_cleared',revision=revision+1,updated_at=clock_timestamp(),last_error_code=null
        where account_id=p_account and request_id=p_request returning * into j;
    end if;
    return jsonb_build_object('status',j.status,'revision',j.revision::text);
end;
$$;

create function dayora_api.deletion_finish(p_account uuid,p_request uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j dayora_internal.account_deletion_jobs;
begin
    select * into j from dayora_internal.account_deletion_jobs
        where account_id=p_account and request_id=p_request for update;
    if not found then return '{"status":"unavailable"}'; end if;
    if j.status='data_cleared' and not dayora_internal.auth_user_exists(p_account) then
        update dayora_internal.account_deletion_jobs set status='completed',completed_at=clock_timestamp(),
            updated_at=clock_timestamp(),revision=revision+1,last_error_code=null
        where account_id=p_account and request_id=p_request returning * into j;
    end if;
    return jsonb_build_object('status',j.status,'revision',j.revision::text);
end;
$$;

create function dayora_api.deletion_retry(p_account uuid,p_request uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare j dayora_internal.account_deletion_jobs;
begin
    update dayora_internal.account_deletion_jobs set
        last_error_code=case status when 'fenced' then 'retry_cleanup' else 'retry_auth' end,
        revision=revision+1,updated_at=clock_timestamp()
    where account_id=p_account and request_id=p_request and status<>'completed' returning * into j;
    if not found then return '{"status":"unavailable"}'; end if;
    return jsonb_build_object('status',j.status,'revision',j.revision::text);
end;
$$;

create function dayora_api.deletion_status(p_account uuid,p_request uuid,p_capability text)
returns jsonb language sql security definer set search_path = '' as $$
    select coalesce((
        select jsonb_strip_nulls(jsonb_build_object('status',j.status,'revision',j.revision::text,
            'retry',j.last_error_code)) from dayora_internal.account_deletion_jobs j
        where j.account_id=p_account and j.request_id=p_request
          and j.capability_expires_at>statement_timestamp() and p_capability ~ '^[A-Za-z0-9_-]{43,128}$'
          and j.status_capability_digest=sha256(convert_to(p_capability,'UTF8'))
    ),'{"status":"unavailable"}'::jsonb)
$$;

create function dayora_api.prune_deletion_status(p_limit integer default 100)
returns integer language plpgsql security definer set search_path = '' as $$
declare removed integer;
begin
    if p_limit is null or p_limit not between 1 and 1000 then
        raise exception 'invalid status retention batch' using errcode='22023';
    end if;
    delete from dayora_internal.account_deletion_jobs j using (
        select account_id,request_id from dayora_internal.account_deletion_jobs
        where status='completed' and capability_expires_at<=statement_timestamp()
        order by capability_expires_at,account_id,request_id limit p_limit
        for update skip locked
    ) stale where j.account_id=stale.account_id and j.request_id=stale.request_id;
    get diagnostics removed = row_count;
    return removed;
end;
$$;

alter function dayora_api.purge_expired_trash(uuid,integer) owner to dayora_worker;
alter function dayora_api.compact_sync(uuid) owner to dayora_worker;
alter function dayora_api.deletion_begin(uuid,uuid,text) owner to dayora_worker;
alter function dayora_api.deletion_clear(uuid,uuid) owner to dayora_worker;
alter function dayora_api.deletion_finish(uuid,uuid) owner to dayora_worker;
alter function dayora_api.deletion_retry(uuid,uuid) owner to dayora_worker;
alter function dayora_api.deletion_status(uuid,uuid,text) owner to dayora_worker;
alter function dayora_api.prune_deletion_status(integer) owner to dayora_worker;
revoke execute on function dayora_api.purge_expired_trash(uuid,integer),dayora_api.compact_sync(uuid),
    dayora_api.deletion_begin(uuid,uuid,text),dayora_api.deletion_clear(uuid,uuid),
    dayora_api.deletion_finish(uuid,uuid),dayora_api.deletion_retry(uuid,uuid),
    dayora_api.deletion_status(uuid,uuid,text),dayora_api.prune_deletion_status(integer)
    from public,anon,authenticated,service_role;
grant execute on function dayora_api.purge_expired_trash(uuid,integer),dayora_api.compact_sync(uuid),
    dayora_api.deletion_begin(uuid,uuid,text),dayora_api.deletion_clear(uuid,uuid),
    dayora_api.deletion_finish(uuid,uuid),dayora_api.deletion_retry(uuid,uuid),
    dayora_api.deletion_status(uuid,uuid,text),dayora_api.prune_deletion_status(integer) to service_role;

revoke create on schema dayora_internal from dayora_rpc,dayora_gate,dayora_worker;
revoke create on schema dayora_api from dayora_rpc,dayora_worker;
alter default privileges for role dayora_rpc,dayora_gate,dayora_worker revoke execute on functions from public;

-- Separate Auth/head inspection from scoped data access and maintenance.
grant create on schema dayora_internal to dayora_gate, dayora_rpc, dayora_worker;
grant create on schema dayora_api to dayora_rpc, dayora_worker;
grant select on dayora_internal.account_sync_heads to dayora_gate;
create policy gate_read_head on dayora_internal.account_sync_heads
    for select to dayora_gate using (true);

create function dayora_internal.verified(p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
    select p_account is not null and p_account = auth.uid() and exists (
        select 1 from auth.users u
        where u.id = p_account and u.email_confirmed_at is not null and
              u.deleted_at is null and not u.is_anonymous and
              (u.banned_until is null or u.banned_until <= statement_timestamp())
    )
$$;
alter function dayora_internal.verified(uuid) owner to dayora_gate;

create function dayora_internal.admitted(p_account uuid)
returns boolean language sql stable security definer set search_path = '' as $$
    select dayora_internal.verified(p_account) and exists (
        select 1 from dayora_internal.account_sync_heads h
        where h.account_id = p_account and h.status = 'active'
    )
$$;
alter function dayora_internal.admitted(uuid) owner to dayora_gate;
revoke execute on function dayora_internal.verified(uuid), dayora_internal.admitted(uuid)
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.verified(uuid), dayora_internal.admitted(uuid) to dayora_rpc;

create policy rpc_head_select on dayora_internal.account_sync_heads for select to dayora_rpc
    using (account_id = auth.uid() and status = 'active' and dayora_internal.verified(account_id));
create policy rpc_head_insert on dayora_internal.account_sync_heads for insert to dayora_rpc
    with check (account_id = auth.uid() and status = 'active' and dayora_internal.verified(account_id));
create policy rpc_head_update on dayora_internal.account_sync_heads for update to dayora_rpc
    using (account_id = auth.uid() and status = 'active' and dayora_internal.verified(account_id))
    with check (account_id = auth.uid() and status = 'active' and dayora_internal.verified(account_id));

grant select, insert on dayora_internal.account_sync_heads to dayora_rpc;
grant update (head, updated_at) on dayora_internal.account_sync_heads to dayora_rpc;

do $$
declare relation regclass;
begin
    for relation in
        select c.oid::regclass from pg_catalog.pg_class c
        join pg_catalog.pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname in ('dayora_domain', 'dayora_internal')
    loop
        execute pg_catalog.format('create policy worker_access on %s to dayora_worker using (true) with check (true)', relation);
    end loop;
end;
$$;

do $$
declare relation regclass;
begin
    for relation in
        select c.oid::regclass from pg_catalog.pg_class c
        join pg_catalog.pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and
            (n.nspname = 'dayora_domain' or (n.nspname = 'dayora_internal' and
                c.relname in ('sync_receipts', 'sync_changes', 'retired_entities')))
    loop
        execute pg_catalog.format(
            'create policy rpc_scope on %s to dayora_rpc using (account_id = auth.uid() and dayora_internal.admitted(account_id)) with check (account_id = auth.uid() and dayora_internal.admitted(account_id))',
            relation
        );
    end loop;
end;
$$;

revoke all on all tables in schema dayora_domain, dayora_internal
    from public, anon, authenticated, service_role;
grant select, insert, update on all tables in schema dayora_domain to dayora_rpc;
grant delete on dayora_domain.notes to dayora_rpc;
grant select, insert on dayora_internal.sync_changes, dayora_internal.sync_receipts,
    dayora_internal.retired_entities to dayora_rpc;

grant select, delete on all tables in schema dayora_domain to dayora_worker;
grant select, update, delete on dayora_internal.account_sync_heads to dayora_worker;
grant select, insert, delete on dayora_internal.sync_changes, dayora_internal.retired_entities to dayora_worker;
grant select, delete on dayora_internal.sync_receipts to dayora_worker;
grant select, insert, update, delete on dayora_internal.account_deletion_jobs to dayora_worker;

create function dayora_internal.lock_account()
returns dayora_internal.account_sync_heads language plpgsql set search_path = '' as $$
declare locked dayora_internal.account_sync_heads;
begin
    select * into locked from dayora_internal.account_sync_heads
    where account_id = auth.uid() and status = 'active' for update;
    if not found then
        raise exception 'Dayora account admission required' using errcode = '42501';
    end if;
    return locked;
end;
$$;

create function dayora_internal.emit(p_account uuid, p_keys jsonb, p_time timestamptz)
returns bigint language plpgsql set search_path = '' as $$
declare seq bigint;
begin
    update dayora_internal.account_sync_heads set head = head + 1, updated_at = p_time
    where account_id = p_account returning head into strict seq;
    insert into dayora_internal.sync_changes(account_id, change_seq, affected_keys, recorded_at)
    values (p_account, seq, p_keys, p_time);
    return seq;
end;
$$;
revoke execute on function dayora_internal.lock_account(),
    dayora_internal.emit(uuid,jsonb,timestamptz) from public, anon, authenticated, service_role;
grant execute on function dayora_internal.lock_account() to dayora_rpc;
grant execute on function dayora_internal.emit(uuid,jsonb,timestamptz) to dayora_rpc, dayora_worker;

create function dayora_api.establish_account()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := auth.uid();
    h dayora_internal.account_sync_heads;
    inserted uuid;
begin
    if dayora_internal.verified(actor) is distinct from true then
        return jsonb_build_object('status', 'auth_required');
    end if;
    insert into dayora_internal.account_sync_heads(account_id) values (actor)
    on conflict do nothing returning account_id into inserted;
    begin
        h := dayora_internal.lock_account();
    exception when insufficient_privilege then
        return jsonb_build_object('status', 'auth_required');
    end;
    if inserted is not null then
        insert into dayora_domain.profiles(account_id) values (actor);
        insert into dayora_domain.user_preferences(account_id) values (actor);
        h.head := dayora_internal.emit(actor,
            '[{"kind":"profile"},{"kind":"preferences"}]'::jsonb, clock_timestamp());
    end if;
    return jsonb_build_object('status','accepted','account_id',actor,'epoch',h.epoch::text,
        'head',h.head::text,'floor',h.low_watermark::text);
end;
$$;
alter function dayora_api.establish_account() owner to dayora_rpc;
revoke execute on function dayora_api.establish_account() from public, anon, authenticated, service_role;
grant execute on function dayora_api.establish_account() to authenticated;

-- Supabase postgres can grant Auth column read permission but cannot grant Auth schema USAGE.
-- Bind platform Auth references at definition time and keep runtime execution least-privileged.
create function dayora_internal.actor()
returns uuid language sql stable set search_path = ''
return auth.uid();

revoke execute on function dayora_internal.actor() from public,anon,authenticated,service_role;
grant execute on function dayora_internal.actor() to dayora_rpc,dayora_gate;

create or replace function dayora_internal.verified(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return p_account is not null and p_account = dayora_internal.actor() and exists (
    select 1 from auth.users u
    where u.id = p_account and u.email_confirmed_at is not null and
          u.deleted_at is null and not u.is_anonymous and
          (u.banned_until is null or u.banned_until <= statement_timestamp())
);

create or replace function dayora_internal.auth_user_exists(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return exists (select 1 from auth.users where id=p_account);

alter policy rpc_head_select on dayora_internal.account_sync_heads
    using (account_id = dayora_internal.actor() and status = 'active'
        and dayora_internal.verified(account_id));
alter policy rpc_head_insert on dayora_internal.account_sync_heads
    with check (account_id = dayora_internal.actor() and status = 'active'
        and dayora_internal.verified(account_id));
alter policy rpc_head_update on dayora_internal.account_sync_heads
    using (account_id = dayora_internal.actor() and status = 'active'
        and dayora_internal.verified(account_id))
    with check (account_id = dayora_internal.actor() and status = 'active'
        and dayora_internal.verified(account_id));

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
            'alter policy rpc_scope on %s using (account_id = dayora_internal.actor() and dayora_internal.admitted(account_id)) with check (account_id = dayora_internal.actor() and dayora_internal.admitted(account_id))',
            relation
        );
    end loop;
end;
$$;

create or replace function dayora_internal.lock_account()
returns dayora_internal.account_sync_heads language plpgsql set search_path = '' as $$
declare locked dayora_internal.account_sync_heads;
begin
    select * into locked from dayora_internal.account_sync_heads
    where account_id = dayora_internal.actor() and status = 'active' for update;
    if not found then
        raise exception 'Dayora account admission required' using errcode = '42501';
    end if;
    return locked;
end;
$$;

create or replace function dayora_api.establish_account()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := dayora_internal.actor();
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

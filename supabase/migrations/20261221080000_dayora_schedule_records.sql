-- Schedule data shares the existing per-account lock, receipt ledger and commit cursor.
create table dayora_domain.schedule_records (
    account_id uuid not null references dayora_domain.profiles(account_id) on delete cascade,
    kind text not null check (kind in ('device','assignment','schedule','occurrence','delivery_preferences')),
    id uuid not null,
    parent uuid,
    body jsonb not null check (jsonb_typeof(body)='object' and octet_length(body::text)<=16384),
    version bigint not null check(version>0),
    updated_at timestamptz not null,
    primary key(account_id,kind,id),
    check ((kind='occurrence')=(parent is not null)),
    check (kind not in ('assignment','delivery_preferences') or id=account_id)
);
alter table dayora_domain.schedule_records enable row level security;
alter table dayora_domain.schedule_records force row level security;
revoke all on dayora_domain.schedule_records from public,anon,authenticated,service_role;
grant select,insert,update on dayora_domain.schedule_records to dayora_rpc;
grant select,delete on dayora_domain.schedule_records to dayora_worker;
create policy rpc_scope on dayora_domain.schedule_records to dayora_rpc
    using (account_id=auth.uid() and dayora_internal.admitted(account_id))
    with check (account_id=auth.uid() and dayora_internal.admitted(account_id));
create policy worker_access on dayora_domain.schedule_records to dayora_worker using (true);

alter function dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)
    rename to apply_notes_operation;
create function dayora_internal.apply_operation(
    p_account uuid,p_seq bigint,p_command text,p_id uuid,p_parent uuid,
    p_expected bigint,p_body jsonb,p_time timestamptz
) returns jsonb language plpgsql set search_path='' as $$
declare
    family text := split_part(p_command,'.',1);
    prior dayora_domain.schedule_records;
    payload jsonb := p_body;
    next_version bigint;
    keys jsonb;
    invalid constant jsonb := '{"status":"rejected","reason":"invalid_schedule"}';
begin
    if family not in ('device','assignment','schedule','occurrence','delivery_preferences') then
        return dayora_internal.apply_notes_operation(p_account,p_seq,p_command,p_id,p_parent,p_expected,p_body,p_time);
    end if;
    if p_id is null or (p_parent is not null)<>(family='occurrence')
       or p_command not in (family||'.save','schedule.delete')
       or jsonb_typeof(payload) is distinct from 'object'
       or payload ?| array['account_id','version','id','parent','deleted','retired','updated_at'] then
        return invalid;
    end if;
    select * into prior from dayora_domain.schedule_records
        where account_id=p_account and kind=family and id=p_id;
    if prior.body->>'deleted'='true' then return '{"status":"terminal"}'; end if;
    if prior.version is distinct from p_expected then return '{"status":"conflict"}'; end if;
    next_version := coalesce(prior.version,0)+1;
    keys := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind',family,'id',p_id,'parent',p_parent)));
    if p_command='schedule.delete' then
        if prior.version is null then return invalid; end if;
        payload := jsonb_build_object('deleted',true,'enabled',false,'type',prior.body->>'type');
    elsif family='schedule' then
        if (payload->>'type' in ('alarm','reminder')
            and (prior.version is null or prior.body->>'type'=payload->>'type')
            and length(btrim(payload->>'title')) between 1 and 160
            and length(coalesce(payload->>'message',''))<=2000
            and jsonb_typeof(payload->'enabled')='boolean'
            and payload->>'anchor' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$'
            and (payload->>'anchor')::timestamp is not null
            and exists(select 1 from pg_catalog.pg_timezone_names where name=payload->>'zone')
            and payload->>'repeat' in ('ONCE','DAILY','WEEKLY','MONTHLY','CUSTOM')
            and jsonb_typeof(payload->'days')='array'
            and jsonb_array_length(payload->'days')<=7
            and (payload->>'repeat'='CUSTOM')=(jsonb_array_length(payload->'days')>0)
            and (payload->'days') <@ '[1,2,3,4,5,6,7]'::jsonb) is not true then return invalid; end if;
    elsif family='occurrence' then
        if (prior.version is not null and prior.parent<>p_parent)
           or prior.body->>'state'='completed'
           or coalesce(payload->>'state','') not in ('scheduled','delivered','snoozed','dismissed','missed','blocked','cancelled','completed')
           or not exists(select 1 from dayora_domain.schedule_records
               where account_id=p_account and kind='schedule' and id=p_parent
               and not (body ? 'deleted') and (payload->>'state'<>'completed' or body->>'type'='reminder'))
           then return invalid; end if;
        keys := jsonb_build_array(jsonb_build_object('kind','schedule','id',p_parent)) || keys;
    elsif family='assignment' then
        if p_id<>p_account or not exists(select 1 from dayora_domain.schedule_records
           where account_id=p_account and kind='device' and id=(payload->>'device')::uuid
             and body->'active'='true'::jsonb) then return invalid; end if;
        if prior.version is not null and prior.body->>'device' is distinct from payload->>'device'
           and payload->'confirm_transfer' is distinct from 'true'::jsonb then return invalid; end if;
        payload := jsonb_build_object('device',payload->>'device');
    elsif family='device' and jsonb_typeof(payload->'active') is distinct from 'boolean' then
        return invalid;
    end if;
    insert into dayora_domain.schedule_records values(p_account,family,p_id,p_parent,payload,next_version,p_time)
        on conflict(account_id,kind,id) do update set body=excluded.body,version=excluded.version,updated_at=p_time;
    return jsonb_build_object('status','accepted','version',next_version::text,'keys',keys);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    return invalid;
end;
$$;
revoke execute on function dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)
    from public,anon,authenticated,service_role;
grant execute on function dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)
    to dayora_rpc;

create or replace function dayora_internal.project_key(
    p_account uuid,p_kind text,p_id uuid,p_parent uuid
)
returns jsonb language plpgsql set search_path = '' as $$
declare value jsonb;
begin
    if p_kind in ('schedule','occurrence','device','assignment','delivery_preferences') then
        select body || jsonb_build_object('account_id',account_id,'id',id,'parent',parent,
            'version',version::text,'updated_at',updated_at) into value
        from dayora_domain.schedule_records where account_id=p_account and kind=p_kind
            and id=p_id and parent is not distinct from p_parent;
        return value;
    end if;
    if p_kind='label_memberships_retired' then
        select jsonb_build_object('retired',true,'version',r.final_version::text,
            'scope','label_memberships') into value
        from dayora_internal.retired_entities r
        where r.account_id=p_account and r.entity_type='label' and r.entity_id=p_id;
        return value;
    end if;
    if p_kind in ('note','item','label') then
        select jsonb_build_object('retired',true,'version',r.final_version::text)
        into value from dayora_internal.retired_entities r
        where r.account_id=p_account and r.entity_type=p_kind and r.entity_id=p_id;
        if found then
            return value;
        end if;
    end if;
    case p_kind
        when 'profile' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text)
            into value from dayora_domain.profiles x where x.account_id=p_account;
        when 'preferences' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text)
            into value from dayora_domain.user_preferences x where x.account_id=p_account;
        when 'note' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text)
            into value from dayora_domain.notes x where x.account_id=p_account and x.note_id=p_id;
        when 'item' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text,'position',x.position::text)
            into value from dayora_domain.checklist_items x
            where x.account_id=p_account and x.item_id=p_id and x.note_id=p_parent;
        when 'label' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text)
            into value from dayora_domain.labels x where x.account_id=p_account and x.label_id=p_id;
        when 'membership' then
            select to_jsonb(x)||jsonb_build_object('version',x.version::text)
            into value from dayora_domain.note_labels x
            where x.account_id=p_account and x.label_id=p_id and x.note_id=p_parent;
        else return null;
    end case;
    return value;
end;
$$;

create or replace function dayora_api.get_entity(p_kind text,p_id uuid default null,p_parent uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h dayora_internal.account_sync_heads;
declare value jsonb;
begin
    h := dayora_internal.lock_account();
    if p_kind is null or not (
        (p_kind in ('profile','preferences') and p_id is null and p_parent is null) or
        (p_kind in ('note','label','schedule','device','assignment','delivery_preferences') and p_id is not null and p_parent is null) or
        (p_kind in ('item','membership','occurrence') and p_id is not null and p_parent is not null)
    ) then
        return '{"status":"rejected","reason":"invalid_key"}';
    end if;
    value := dayora_internal.project_key(h.account_id,p_kind,p_id,p_parent);
    if value is null then
        return '{"status":"unavailable"}';
    end if;
    if p_kind='item' and value ? 'retired' then
        -- The minimal retired item record has no parent association.
        return '{"status":"unavailable"}';
    end if;
    return jsonb_build_object('status','accepted','value',value);
exception when insufficient_privilege then
    return '{"status":"auth_required"}';
end;
$$;

create or replace function dayora_api.snapshot_page(
    p_account uuid,p_epoch bigint,p_start bigint,p_kind text,
    p_after_id uuid default null,p_after_parent uuid default null,p_limit integer default 25
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    records jsonb := '[]';
    after_id uuid := p_after_id;
    after_parent uuid := p_after_parent;
    record_key record;
    item jsonb;
    seen integer := 0;
    budget integer := 0;
    more_rows boolean := false;
begin
    h := dayora_internal.lock_account();
    if p_account is distinct from h.account_id or p_epoch is null or p_start is null or
       p_start > h.head or p_start < 0 or p_limit is null or p_limit not between 1 and 100 or
       p_kind is null or p_kind not in ('profile','preferences','note','item','label','membership','schedule','occurrence','device','assignment','delivery_preferences') or
       (p_kind='membership' and (p_after_id is null) <> (p_after_parent is null)) or
       (p_kind<>'membership' and p_after_parent is not null) then
        return '{"status":"rejected","reason":"invalid_snapshot_request"}';
    end if;
    if p_epoch <> h.epoch or p_start < h.low_watermark then
        return jsonb_build_object('status','snapshot_required','epoch',h.epoch::text,
            'floor',h.low_watermark::text);
    end if;

    for record_key in
        select candidates.id,candidates.parent from (
            select s.id,s.parent from dayora_domain.schedule_records s
                where s.account_id=h.account_id and s.kind=p_kind and (p_after_id is null or s.id>p_after_id)
            union all
            select null::uuid as id,null::uuid as parent where p_kind in ('profile','preferences')
            union all
            select n.note_id,null::uuid from dayora_domain.notes n where p_kind='note' and n.account_id=h.account_id
                and (p_after_id is null or n.note_id>p_after_id)
            union all
            select i.item_id,i.note_id from dayora_domain.checklist_items i where p_kind='item' and i.account_id=h.account_id
                and i.removed_at is null and (p_after_id is null or i.item_id>p_after_id)
            union all
            select l.label_id,null::uuid from dayora_domain.labels l where p_kind='label' and l.account_id=h.account_id
                and l.removed_at is null and (p_after_id is null or l.label_id>p_after_id)
            union all
            select m.label_id,m.note_id from dayora_domain.note_labels m
                join dayora_domain.labels l using (account_id,label_id)
                where p_kind='membership' and m.account_id=h.account_id and l.removed_at is null
                and (p_after_id is null or (m.note_id,m.label_id)>(p_after_parent,p_after_id))
        ) candidates
        order by case when p_kind='membership' then candidates.parent end,candidates.id
        limit p_limit+1
    loop
        item := dayora_internal.project_key(h.account_id,p_kind,record_key.id,record_key.parent);
        if seen=p_limit or (seen>0 and budget+octet_length(item::text)>2097152) then
            more_rows := true;
            exit;
        end if;
        records := records || jsonb_build_array(item);
        seen := seen+1;
        budget := budget+octet_length(item::text);
        after_id := record_key.id;
        after_parent := case when p_kind='membership' then record_key.parent end;
    end loop;
    return jsonb_build_object('status','accepted','account_id',h.account_id,'epoch',h.epoch::text,
        'head',h.head::text,'start',p_start::text,'kind',p_kind,'after_id',after_id,
        'after_parent',after_parent,'more',more_rows,'records',records);
exception when insufficient_privilege then
    return '{"status":"auth_required"}';
end;
$$;

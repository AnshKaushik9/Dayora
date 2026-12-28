create function dayora_internal.project_key(
    p_account uuid,p_kind text,p_id uuid,p_parent uuid
)
returns jsonb language plpgsql set search_path = '' as $$
declare value jsonb;
begin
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

create function dayora_api.get_entity(p_kind text,p_id uuid default null,p_parent uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h dayora_internal.account_sync_heads;
declare value jsonb;
begin
    h := dayora_internal.lock_account();
    if p_kind is null or not (
        (p_kind in ('profile','preferences') and p_id is null and p_parent is null) or
        (p_kind in ('note','label') and p_id is not null and p_parent is null) or
        (p_kind in ('item','membership') and p_id is not null and p_parent is not null)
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

create function dayora_api.sync_state()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare h dayora_internal.account_sync_heads;
begin
    h := dayora_internal.lock_account();
    return jsonb_build_object('status','accepted','account_id',h.account_id,
        'epoch',h.epoch::text,'head',h.head::text,'floor',h.low_watermark::text);
exception when insufficient_privilege then
    return '{"status":"auth_required"}';
end;
$$;

create function dayora_api.pull(
    p_account uuid,p_epoch bigint,p_after bigint,p_upper bigint default null,p_limit integer default 10
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    upper_bound bigint;
    cursor_after bigint;
    batch jsonb := '[]';
    projection jsonb;
    projected_group jsonb;
    key_value jsonb;
    key_kind text;
    key_id uuid;
    key_parent uuid;
    row_value jsonb;
    included_notes uuid[];
    included_labels uuid[];
    rows_bytes integer := 0;
    projection_bytes integer;
    change_group dayora_internal.sync_changes;
begin
    h := dayora_internal.lock_account();
    if p_account is distinct from h.account_id or p_epoch is null or
       p_after is null or p_after < 0 or p_limit is null or p_limit not between 1 and 50 then
        return '{"status":"rejected","reason":"invalid_cursor"}';
    end if;
    if p_epoch <> h.epoch or p_after < h.low_watermark then
        return jsonb_build_object('status','snapshot_required','epoch',h.epoch::text,
            'floor',h.low_watermark::text);
    end if;
    upper_bound := coalesce(p_upper,h.head);
    if upper_bound > h.head or upper_bound < p_after then
        return '{"status":"rejected","reason":"invalid_upper"}';
    end if;
    cursor_after := p_after;
    for change_group in select * from dayora_internal.sync_changes
        where account_id=h.account_id and change_seq>p_after and change_seq<=upper_bound
        order by change_seq limit p_limit
    loop
        projection := '[]'::jsonb;
        included_notes := array[]::uuid[];
        included_labels := array[]::uuid[];
        for key_value in select value from jsonb_array_elements(change_group.affected_keys) loop
            key_kind := key_value->>'kind';
            key_id := (key_value->>'id')::uuid;
            key_parent := (key_value->>'parent')::uuid;
            row_value := dayora_internal.project_key(h.account_id,key_kind,key_id,key_parent);
            projection := projection || jsonb_build_array(jsonb_build_object('key',key_value,'value',row_value));
            if (key_kind='item' and coalesce(row_value->>'retired','false')='false' and row_value is not null)
               or (key_kind='membership' and row_value->>'linked'='true') then
                if not key_parent=any(included_notes) then
                    included_notes := array_append(included_notes,key_parent);
                    projection := projection || jsonb_build_array(jsonb_build_object(
                        'key',jsonb_build_object('kind','note','id',key_parent),
                        'value',dayora_internal.project_key(h.account_id,'note',key_parent,null)));
                end if;
                if key_kind='membership' and not key_id=any(included_labels) then
                    included_labels := array_append(included_labels,key_id);
                    projection := projection || jsonb_build_array(jsonb_build_object(
                        'key',jsonb_build_object('kind','label','id',key_id),
                        'value',dayora_internal.project_key(h.account_id,'label',key_id,null)));
                end if;
            end if;
        end loop;
        projected_group := jsonb_build_object('seq',change_group.change_seq::text,'records',projection);
        projection_bytes := octet_length(projected_group::text);
        if projection_bytes > 2097152 then
            if cursor_after=p_after then
                return jsonb_build_object('status','snapshot_required','epoch',h.epoch::text,
                    'floor',h.low_watermark::text,'reason','large_group');
            end if;
            exit;
        end if;
        exit when rows_bytes + projection_bytes > 2097152;
        batch := batch || jsonb_build_array(projected_group);
        rows_bytes := rows_bytes + projection_bytes;
        cursor_after := change_group.change_seq;
    end loop;
    return jsonb_build_object('status','accepted','account_id',h.account_id,'epoch',h.epoch::text,
        'floor',h.low_watermark::text,'after',cursor_after::text,'upper',upper_bound::text,
        'more',cursor_after<upper_bound,'groups',batch);
exception when insufficient_privilege then
    return '{"status":"auth_required"}';
end;
$$;

create function dayora_api.snapshot_page(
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
       p_kind is null or p_kind not in ('profile','preferences','note','item','label','membership') or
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

create function dayora_api.note_children(
    p_note uuid,p_kind text,p_head bigint default null,p_after_id uuid default null,
    p_after_position bigint default null,p_limit integer default 25
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    result jsonb := '[]';
    anchor uuid := p_after_id;
    rank_after bigint := p_after_position;
    child record;
    seen integer := 0;
    more_rows boolean := false;
begin
    h := dayora_internal.lock_account();
    if p_note is null or p_kind is null or p_kind not in ('item','membership') or
       p_limit is null or p_limit not between 1 and 100 or
       (p_after_id is not null and p_head is null) or
       (p_kind='item' and (p_after_id is null) <> (p_after_position is null)) or
       (p_kind='membership' and p_after_position is not null) then
        return '{"status":"rejected","reason":"invalid_children_request"}';
    end if;
    if p_head is not null and p_head <> h.head then
        return '{"status":"restart_required"}';
    end if;
    if not exists (select 1 from dayora_domain.notes where account_id=h.account_id and note_id=p_note) then
        return '{"status":"unavailable"}';
    end if;
    for child in
        select candidates.id,candidates.rank from (
            select i.item_id as id,i.position as rank from dayora_domain.checklist_items i
            where p_kind='item' and i.account_id=h.account_id and i.note_id=p_note and i.removed_at is null
              and (p_after_id is null or (i.position,i.item_id)>(p_after_position,p_after_id))
            union all
            select m.label_id,null::bigint from dayora_domain.note_labels m
            where p_kind='membership' and m.account_id=h.account_id and m.note_id=p_note and m.linked
              and (p_after_id is null or m.label_id>p_after_id)
        ) candidates order by candidates.rank,candidates.id limit p_limit+1
    loop
        if seen=p_limit then
            more_rows := true;
            exit;
        end if;
        result := result || jsonb_build_array(
            dayora_internal.project_key(h.account_id,p_kind,child.id,p_note));
        anchor := child.id;
        rank_after := child.rank;
        seen := seen+1;
    end loop;
    return jsonb_build_object('status','accepted','head',h.head::text,'after_id',anchor,
        'after_position',rank_after::text,'more',more_rows,'records',result);
exception when insufficient_privilege then
    return '{"status":"auth_required"}';
end;
$$;

alter function dayora_api.note_children(uuid,text,bigint,uuid,bigint,integer) owner to dayora_rpc;
revoke execute on function dayora_api.note_children(uuid,text,bigint,uuid,bigint,integer)
    from public,anon,authenticated,service_role;
grant execute on function dayora_api.note_children(uuid,text,bigint,uuid,bigint,integer) to authenticated;

revoke execute on function dayora_internal.project_key(uuid,text,uuid,uuid)
    from public,anon,authenticated,service_role;
grant execute on function dayora_internal.project_key(uuid,text,uuid,uuid) to dayora_rpc;
alter function dayora_api.get_entity(text,uuid,uuid) owner to dayora_rpc;
alter function dayora_api.sync_state() owner to dayora_rpc;
alter function dayora_api.pull(uuid,bigint,bigint,bigint,integer) owner to dayora_rpc;
alter function dayora_api.snapshot_page(uuid,bigint,bigint,text,uuid,uuid,integer) owner to dayora_rpc;
revoke execute on function dayora_api.get_entity(text,uuid,uuid),dayora_api.sync_state(),
    dayora_api.pull(uuid,bigint,bigint,bigint,integer),
    dayora_api.snapshot_page(uuid,bigint,bigint,text,uuid,uuid,integer)
    from public,anon,authenticated,service_role;
grant execute on function dayora_api.get_entity(text,uuid,uuid),dayora_api.sync_state(),
    dayora_api.pull(uuid,bigint,bigint,bigint,integer),
    dayora_api.snapshot_page(uuid,bigint,bigint,text,uuid,uuid,integer) to authenticated;

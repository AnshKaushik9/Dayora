create function dayora_internal.purge_note(p_account uuid,p_note uuid,p_seq bigint,p_time timestamptz)
returns bigint language plpgsql set search_path = '' as $$
declare retired_version bigint;
begin
    select version + 1 into strict retired_version from dayora_domain.notes
    where account_id = p_account and note_id = p_note and trashed_at is not null;
    insert into dayora_internal.retired_entities
    select p_account,'item',item_id,version+1,p_time,p_seq from dayora_domain.checklist_items
    where account_id = p_account and note_id = p_note on conflict do nothing;
    insert into dayora_internal.retired_entities values
        (p_account,'note',p_note,retired_version,p_time,p_seq);
    delete from dayora_domain.notes where account_id = p_account and note_id = p_note;
    return retired_version;
end;
$$;

create function dayora_internal.reorder_items(
    p_account uuid,p_note uuid,p_items jsonb,p_time timestamptz
)
returns jsonb language plpgsql set search_path = '' as $$
declare
    entry jsonb;
    requested_id uuid;
    seen uuid[] := array[]::uuid[];
    current_version bigint;
    keys jsonb := '[]';
begin
    if jsonb_typeof(p_items) is distinct from 'array' then
        return '{"status":"rejected","reason":"invalid_reorder"}';
    end if;
    if jsonb_array_length(p_items) not between 1 and 50 or not exists (
        select 1 from dayora_domain.notes where account_id=p_account and note_id=p_note
            and kind='checklist' and trashed_at is null
    ) then
        return '{"status":"rejected","reason":"invalid_reorder"}';
    end if;
    for entry in select value from jsonb_array_elements(p_items) loop
        if jsonb_typeof(entry) is distinct from 'object' or
           coalesce(entry->>'id','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
           jsonb_typeof(entry->'expected') is distinct from 'string' or
           coalesce(entry->>'expected','') !~ '^[1-9][0-9]{0,18}$' or
           jsonb_typeof(entry->'position') is distinct from 'string' or
           coalesce(entry->>'position','') !~ '^(0|[1-9][0-9]{0,18})$' then
            return '{"status":"rejected","reason":"invalid_reorder"}';
        end if;
        if exists (select 1 from jsonb_object_keys(entry) k where k not in ('id','expected','position')) then
            return '{"status":"rejected","reason":"invalid_reorder"}';
        end if;
        requested_id := (entry->>'id')::uuid;
        if requested_id=any(seen) then
            return '{"status":"rejected","reason":"duplicate_item"}';
        end if;
        select i.version into current_version from dayora_domain.checklist_items i
        where i.account_id=p_account and i.note_id=p_note and i.item_id=requested_id
            and i.removed_at is null;
        if not found then return '{"status":"rejected","reason":"unavailable"}'; end if;
        if current_version <> (entry->>'expected')::bigint then
            return jsonb_build_object('status','conflict','version',current_version::text);
        end if;
        seen := array_append(seen,requested_id);
        keys := keys || jsonb_build_array(jsonb_build_object('kind','item','id',requested_id,'parent',p_note));
    end loop;
    update dayora_domain.checklist_items i
    set position=(requested.entry->>'position')::bigint,version=i.version+1,updated_at=p_time
    from jsonb_array_elements(p_items) as requested(entry)
    where i.account_id=p_account and i.note_id=p_note and i.item_id=(requested.entry->>'id')::uuid;
    return jsonb_build_object('status','accepted','keys',keys);
end;
$$;

create function dayora_internal.apply_operation(
    p_account uuid,p_seq bigint,p_command text,p_id uuid,p_parent uuid,
    p_expected bigint,p_body jsonb,p_time timestamptz
)
returns jsonb language plpgsql set search_path = '' as $$
declare
    family text := split_part(p_command,'.',1);
    action text := split_part(p_command,'.',2);
    fields text[];
    field text;
    current_version bigint;
    next_version bigint;
    removed timestamptz;
    deadline timestamptz;
    label_name text;
    affected jsonb;
    extra_keys jsonb;
begin
    if jsonb_typeof(p_body) is distinct from 'object' then
        return '{"status":"rejected","reason":"invalid_command"}';
    end if;
    if p_command='item.reorder' then
        if p_id is null or p_parent is not null or p_expected is not null or
           p_body - 'items' <> '{}'::jsonb then
            return '{"status":"rejected","reason":"invalid_reorder"}';
        end if;
        return dayora_internal.reorder_items(p_account,p_id,p_body->'items',p_time);
    end if;
    fields := case p_command
        when 'profile.update' then array['display_name']
        when 'preferences.update' then array['appearance']
        when 'note.create' then array['kind','title','body','color_id','pinned']
        when 'note.update' then array['title','body','color_id']
        when 'note.pin' then array['pinned']
        when 'note.archive' then array['archived']
        when 'item.create' then array['content','completed','position']
        when 'item.update' then array['content','completed','position']
        when 'label.create' then array['name']
        when 'label.update' then array['name']
        when 'note.trash' then array[]::text[]
        when 'note.restore' then array[]::text[]
        when 'note.purge' then array[]::text[]
        when 'item.remove' then array[]::text[]
        when 'label.remove' then array[]::text[]
        when 'membership.link' then array[]::text[]
        when 'membership.unlink' then array[]::text[]
        else null end;
    if fields is null or exists (
        select 1 from jsonb_object_keys(p_body) k where not k = any(fields)
    ) then
        return '{"status":"rejected","reason":"invalid_command"}';
    end if;
    if (family in ('profile','preferences') and (p_id is not null or p_parent is not null)) or
       (family in ('note','label') and (p_id is null or p_parent is not null)) or
       (family in ('item','membership') and (p_id is null or p_parent is null)) or
       (p_expected is not null and p_expected < 1) then
        return '{"status":"rejected","reason":"invalid_key"}';
    end if;
    if (p_command in ('profile.update','preferences.update','note.update','note.pin','note.archive',
                     'item.update','label.create','label.update') and p_body = '{}'::jsonb) or
       (p_command = 'item.create' and not (p_body ? 'position')) then
        return '{"status":"rejected","reason":"missing_field"}';
    end if;
    for field in select jsonb_object_keys(p_body) loop
        if not (
            (field = 'display_name' and jsonb_typeof(p_body->field) in ('string','null')) or
            (field in ('pinned','completed','archived') and jsonb_typeof(p_body->field) = 'boolean') or
            (field = 'position' and jsonb_typeof(p_body->field) = 'string' and
                (p_body->>field) ~ '^(0|[1-9][0-9]{0,18})$') or
            (field in ('appearance','kind','title','body','color_id','content','name')
                and jsonb_typeof(p_body->field) = 'string')
        ) then
            return '{"status":"rejected","reason":"invalid_field"}';
        end if;
    end loop;

    if family in ('note','item','label') then
        select final_version into next_version from dayora_internal.retired_entities
        where account_id = p_account and entity_type = family and entity_id = p_id;
        if found then
            return jsonb_build_object('status','terminal','version',next_version::text);
        end if;
    end if;

    case family
        when 'profile' then
            select version into current_version from dayora_domain.profiles where account_id = p_account;
        when 'preferences' then
            select version into current_version from dayora_domain.user_preferences where account_id = p_account;
        when 'note' then
            select version,trashed_at,purge_after into current_version,removed,deadline
            from dayora_domain.notes where account_id = p_account and note_id = p_id;
        when 'item' then
            if not exists (select 1 from dayora_domain.notes where account_id = p_account and
                note_id = p_parent and kind = 'checklist' and trashed_at is null) then
                return '{"status":"rejected","reason":"missing_parent"}';
            end if;
            select version,removed_at into current_version,removed from dayora_domain.checklist_items
            where account_id = p_account and note_id = p_parent and item_id = p_id;
        when 'label' then
            select version,removed_at into current_version,removed from dayora_domain.labels
            where account_id = p_account and label_id = p_id;
        when 'membership' then
            if not exists (select 1 from dayora_domain.notes where account_id = p_account and note_id = p_parent
                           and (action = 'unlink' or trashed_at is null)) or
               not exists (select 1 from dayora_domain.labels where account_id = p_account and label_id = p_id
                           and removed_at is null) then
                return '{"status":"rejected","reason":"missing_parent"}';
            end if;
            select version into current_version from dayora_domain.note_labels
            where account_id = p_account and note_id = p_parent and label_id = p_id;
    end case;

    if action = 'create' or (p_command = 'membership.link' and current_version is null) then
        if p_expected is not null then
            return '{"status":"rejected","reason":"unexpected_version"}';
        end if;
        if current_version is not null then
            return jsonb_build_object('status','conflict','version',current_version::text);
        end if;
    elsif current_version is null then
        return '{"status":"rejected","reason":"unavailable"}';
    elsif p_expected is distinct from current_version then
        return jsonb_build_object('status','conflict','version',current_version::text);
    end if;

    if (removed is not null and action not in ('restore','purge')) or
       (action in ('restore','purge') and removed is null) or
       (action = 'restore' and deadline <= p_time) then
        return '{"status":"rejected","reason":"invalid_state"}';
    end if;
    next_version := coalesce(current_version,0)+1;
    affected := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'kind',family,'id',p_id,'parent',p_parent)));

    case p_command
        when 'profile.update' then
            update dayora_domain.profiles set display_name=p_body->>'display_name',
                version=next_version,updated_at=p_time where account_id=p_account;
        when 'preferences.update' then
            update dayora_domain.user_preferences set appearance=p_body->>'appearance',
                version=next_version,updated_at=p_time where account_id=p_account;
        when 'note.create' then
            insert into dayora_domain.notes(account_id,note_id,kind,title,body,color_id,pinned,created_at,updated_at)
            values(p_account,p_id,coalesce(p_body->>'kind','text'),coalesce(p_body->>'title',''),
                coalesce(p_body->>'body',''),coalesce(p_body->>'color_id','plain'),
                coalesce((p_body->>'pinned')::boolean,false),p_time,p_time);
        when 'note.update','note.pin','note.archive','note.trash','note.restore' then
            update dayora_domain.notes
            set title=coalesce(p_body->>'title',title),body=coalesce(p_body->>'body',body),
                color_id=coalesce(p_body->>'color_id',color_id),pinned=coalesce((p_body->>'pinned')::boolean,pinned),
                archived_at=case when p_body ? 'archived' then
                    case when (p_body->>'archived')::boolean then coalesce(archived_at,p_time) end
                    else archived_at end,
                trashed_at=case action when 'trash' then p_time when 'restore' then null else trashed_at end,
                purge_after=case action when 'trash' then p_time+interval '720 hours'
                    when 'restore' then null else purge_after end,
                version=next_version,updated_at=p_time
            where account_id=p_account and note_id=p_id;
        when 'note.purge' then
            next_version := dayora_internal.purge_note(p_account,p_id,p_seq,p_time);
        when 'item.create' then
            insert into dayora_domain.checklist_items(account_id,item_id,note_id,content,completed,position,created_at,updated_at)
            values(p_account,p_id,p_parent,coalesce(p_body->>'content',''),
                coalesce((p_body->>'completed')::boolean,false),(p_body->>'position')::bigint,p_time,p_time);
        when 'item.update','item.remove' then
            update dayora_domain.checklist_items
            set content=case when action='remove' then '' else coalesce(p_body->>'content',content) end,
                completed=coalesce((p_body->>'completed')::boolean,completed),
                position=coalesce((p_body->>'position')::bigint,position),
                removed_at=case when action='remove' then p_time else null end,
                version=next_version,updated_at=p_time
            where account_id=p_account and item_id=p_id and note_id=p_parent;
            if action='remove' then
                insert into dayora_internal.retired_entities values
                    (p_account,'item',p_id,next_version,p_time,p_seq);
            end if;
        when 'label.create','label.update' then
            if char_length(p_body->>'name') > 80 then
                return '{"status":"rejected","reason":"field_bounds"}';
            end if;
            label_name := dayora_internal.trim_label(p_body->>'name');
            if action='create' then
                insert into dayora_domain.labels(account_id,label_id,name,name_key,created_at,updated_at)
                values(p_account,p_id,label_name,dayora_internal.label_key(label_name),p_time,p_time);
            else
                update dayora_domain.labels set name=label_name,name_key=dayora_internal.label_key(label_name),
                    version=next_version,updated_at=p_time where account_id=p_account and label_id=p_id;
            end if;
        when 'label.remove' then
            update dayora_domain.labels set name='',name_key='',removed_at=p_time,
                version=next_version,updated_at=p_time where account_id=p_account and label_id=p_id;
            insert into dayora_internal.retired_entities values
                (p_account,'label',p_id,next_version,p_time,p_seq);
            with unlinked as (
                update dayora_domain.note_labels set linked=false,version=version+1,updated_at=p_time
                where account_id=p_account and label_id=p_id and linked returning note_id
            )
            select jsonb_agg(jsonb_build_object('kind','membership','id',p_id,'parent',note_id)
                order by note_id) into extra_keys from unlinked;
            affected := affected || coalesce(extra_keys,'[]'::jsonb);
        when 'membership.link','membership.unlink' then
            if current_version is null then
                insert into dayora_domain.note_labels(account_id,note_id,label_id,created_at,updated_at)
                values(p_account,p_parent,p_id,p_time,p_time);
            else
                update dayora_domain.note_labels set linked=(action='link'),
                    version=next_version,updated_at=p_time
                where account_id=p_account and note_id=p_parent and label_id=p_id;
            end if;
    end case;
    if octet_length(affected::text) > 262144 then
        raise exception 'transaction change group exceeds limit' using errcode = '22023';
    end if;
    return jsonb_build_object('status','accepted','version',next_version::text,'keys',affected);
end;
$$;

create function dayora_api.mutate(
    p_op_id uuid,p_epoch bigint,p_command text,p_id uuid,p_parent uuid,p_expected bigint,p_body jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    h dayora_internal.account_sync_heads;
    fingerprint bytea;
    receipt dayora_internal.sync_receipts;
    response jsonb;
    accepted_time timestamptz;
begin
    begin
        h := dayora_internal.lock_account();
    exception when insufficient_privilege then
        return '{"status":"auth_required"}';
    end;
    if p_op_id is null or p_epoch is null or p_epoch < 1 or
       p_command is null or char_length(p_command) > 32 or
       p_body is null or octet_length(p_body::text) > 610000 then
        return '{"status":"rejected","reason":"invalid_envelope"}';
    end if;
    fingerprint := sha256(convert_to(jsonb_build_array(
        p_epoch,p_command,p_id,p_parent,p_expected,p_body)::text,'UTF8'));
    select * into receipt from dayora_internal.sync_receipts
    where account_id=h.account_id and op_id=p_op_id;
    if found then
        if receipt.request_fingerprint <> fingerprint then
            return '{"status":"rejected","reason":"operation_mismatch"}';
        end if;
        return receipt.result;
    end if;
    if p_epoch <> h.epoch then
        return jsonb_build_object('status','stale_epoch','epoch',h.epoch::text);
    end if;
    accepted_time := clock_timestamp();
    begin
        response := dayora_internal.apply_operation(h.account_id,h.head+1,p_command,p_id,p_parent,
            p_expected,p_body,accepted_time);
    exception when check_violation or unique_violation or foreign_key_violation or not_null_violation
                or numeric_value_out_of_range or invalid_parameter_value then
        response := '{"status":"rejected","reason":"constraint"}';
    end;
    if response->>'status'='accepted' then
        perform dayora_internal.emit(h.account_id,response->'keys',accepted_time);
        response := jsonb_strip_nulls(jsonb_build_object('status','accepted','version',response->>'version',
            'change_seq',(h.head+1)::text));
    end if;
    insert into dayora_internal.sync_receipts(account_id,op_id,epoch,request_fingerprint,result,created_at)
    values(h.account_id,p_op_id,p_epoch,fingerprint,response,accepted_time);
    return response;
exception when serialization_failure or deadlock_detected then
    return '{"status":"retryable"}';
end;
$$;

revoke execute on function dayora_internal.reorder_items(uuid,uuid,jsonb,timestamptz)
    from public,anon,authenticated,service_role;
grant execute on function dayora_internal.reorder_items(uuid,uuid,jsonb,timestamptz) to dayora_rpc;
revoke execute on function dayora_internal.purge_note(uuid,uuid,bigint,timestamptz),
    dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)
    from public,anon,authenticated,service_role;
grant execute on function dayora_internal.purge_note(uuid,uuid,bigint,timestamptz) to dayora_rpc,dayora_worker;
grant execute on function dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)
    to dayora_rpc;
alter function dayora_api.mutate(uuid,bigint,text,uuid,uuid,bigint,jsonb) owner to dayora_rpc;
revoke execute on function dayora_api.mutate(uuid,bigint,text,uuid,uuid,bigint,jsonb)
    from public,anon,authenticated,service_role;
grant execute on function dayora_api.mutate(uuid,bigint,text,uuid,uuid,bigint,jsonb) to authenticated;

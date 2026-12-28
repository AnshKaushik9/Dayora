-- Keep the label retirement and its relationship-set invalidation in one change group.
create or replace function dayora_internal.apply_operation(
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
            update dayora_domain.note_labels set linked=false,version=version+1,updated_at=p_time
            where account_id=p_account and label_id=p_id and linked;
            affected := affected || jsonb_build_array(jsonb_build_object(
                'kind','label_memberships_retired','id',p_id));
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

create or replace function dayora_internal.project_key(
    p_account uuid,p_kind text,p_id uuid,p_parent uuid
)
returns jsonb language plpgsql set search_path = '' as $$
declare value jsonb;
begin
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


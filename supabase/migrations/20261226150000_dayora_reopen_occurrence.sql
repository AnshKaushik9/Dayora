-- Lets an account take back a completed reminder on purpose. Any other change to
-- a completed occurrence, such as a late delivery report from another device, is
-- still refused. Everything else in this function is unchanged.
create or replace function dayora_internal.apply_operation(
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
           or (prior.body->>'state'='completed' and (payload->'reopen' is distinct from 'true'::jsonb
               or payload->>'state' not in ('scheduled','delivered','snoozed','dismissed','missed','blocked')))
           or coalesce(payload->>'state','') not in ('scheduled','delivered','snoozed','dismissed','missed','blocked','cancelled','completed')
           or not exists(select 1 from dayora_domain.schedule_records
               where account_id=p_account and kind='schedule' and id=p_parent
               and not (body ? 'deleted') and (payload->>'state'<>'completed' or body->>'type'='reminder'))
           then return invalid; end if;
        payload := payload-'reopen';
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

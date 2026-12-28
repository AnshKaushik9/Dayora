-- More about each signed-in device, the end of every session after a password
-- change, and a record of sign-ins from devices the account has not used before.
--
-- The Auth tables are read, never written. Supabase allows triggers on
-- auth.users and auth.sessions. Both run inside the request of Supabase Auth, so
-- nobody can leave them out by talking to the server without the app.
alter table dayora_internal.account_sessions
    add column label text check (char_length(label) <= 80),
    add column country text check (country ~ '^[A-Z]{2}$'),
    add column reason text check (reason in ('password'));

-- Installations this account has used. Only a digest of a random secret that the
-- app keeps is stored. A device cannot be imitated with what the lists show.
create table dayora_internal.account_devices (
    account_id uuid not null references dayora_internal.account_sync_heads on delete cascade,
    proof bytea not null check (octet_length(proof) = 32),
    session_id uuid not null,
    seen_at timestamptz not null default statement_timestamp(),
    primary key (account_id, proof)
);
-- Sign-ins that may need an email. One row for each session, never a second.
create table dayora_internal.sign_in_notices (
    session_id uuid primary key,
    account_id uuid not null references auth.users on delete cascade,
    signed_in_at timestamptz not null default statement_timestamp(),
    announced boolean not null default false,
    name text, label text, os text, country text,
    attempts smallint not null default 0,
    claimed_at timestamptz,
    sent_at timestamptz
);
create index sign_in_notices_account on dayora_internal.sign_in_notices (account_id);
alter table dayora_internal.account_devices enable row level security;
alter table dayora_internal.account_devices force row level security;
alter table dayora_internal.sign_in_notices enable row level security;
alter table dayora_internal.sign_in_notices force row level security;
revoke all on dayora_internal.account_devices, dayora_internal.sign_in_notices
    from public, anon, authenticated, service_role;
grant select, insert, update on dayora_internal.account_devices to dayora_rpc;
grant select, update, delete on dayora_internal.sign_in_notices to dayora_rpc;
grant select, update on dayora_internal.sign_in_notices to dayora_worker;
create policy rpc_scope on dayora_internal.account_devices to dayora_rpc
    using (account_id = (select dayora_internal.actor())
        and (select dayora_internal.admitted(dayora_internal.actor())))
    with check (account_id = (select dayora_internal.actor())
        and (select dayora_internal.admitted(dayora_internal.actor())));
create policy rpc_scope on dayora_internal.sign_in_notices to dayora_rpc
    using (account_id = (select dayora_internal.actor())
        and (select dayora_internal.admitted(dayora_internal.actor())))
    with check (account_id = (select dayora_internal.actor())
        and (select dayora_internal.admitted(dayora_internal.actor())));
create policy worker_access on dayora_internal.sign_in_notices to dayora_worker using (true);

-- A changed password ends every session at once, the one that changed it too.
-- Supabase Auth keeps that one. From here on Dayora refuses all of them, also
-- with an access token that has not expired yet.
create function dayora_internal.password_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
    insert into dayora_internal.account_sessions as r
        (account_id, session_id, revoked_at, reason)
    select new.id, s.id, statement_timestamp(), 'password'
    from auth.sessions s
    where s.user_id = new.id
      and exists (select 1 from dayora_internal.account_sync_heads h where h.account_id = new.id)
    on conflict (account_id, session_id) do update
        set revoked_at = coalesce(r.revoked_at, excluded.revoked_at),
            reason = case when r.revoked_at is null then excluded.reason else r.reason end;
    return null;
end;
$$;
create trigger dayora_password_changed after update of encrypted_password on auth.users
    for each row when (old.encrypted_password is distinct from new.encrypted_password)
    execute function dayora_internal.password_changed();

-- Runs at the end of the sign-in, when its method is known. The codes of
-- registration and recovery open no data and need no email. An account without
-- any data yet is being used for the first time.
create function dayora_internal.signed_in()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
    insert into dayora_internal.sign_in_notices (session_id, account_id)
    select new.id, new.user_id
    where exists (
        select 1 from auth.mfa_amr_claims c
        where c.session_id = new.id and c.authentication_method in ('password', 'oauth')
    ) and exists (
        select 1 from dayora_internal.account_sync_heads h
        where h.account_id = new.user_id and h.status = 'active'
    )
    on conflict do nothing;
    return null;
exception when others then
    -- A missing email must never keep anybody from signing in.
    raise warning 'dayora sign-in notice: %', sqlstate;
    return null;
end;
$$;
create constraint trigger dayora_signed_in after insert on auth.sessions
    deferrable initially deferred
    for each row execute function dayora_internal.signed_in();

revoke execute on function dayora_internal.password_changed(), dayora_internal.signed_in()
    from public, anon, authenticated, service_role;

-- Country of the request, added by the network in front of Supabase. Missing,
-- unknown (XX) and anonymous (T1) stay empty.
create function dayora_internal.request_country()
returns text language plpgsql stable set search_path = '' as $$
declare
    code text := upper(nullif(current_setting('request.headers', true), '')::json ->> 'cf-ipcountry');
begin
    return case when code ~ '^[A-Z]{2}$' and code <> 'XX' then code end;
exception when others then
    return null;
end;
$$;
revoke execute on function dayora_internal.request_country()
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.request_country() to dayora_rpc;

-- Same name with two more optional values. Older versions of the app call it as before.
drop function dayora_api.register_session(uuid, text, text, text, text);
create function dayora_api.register_session(
    p_device uuid default null, p_name text default null, p_kind text default null,
    p_os text default null, p_app text default null, p_label text default null,
    p_proof text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    owner uuid := dayora_internal.actor();
    here uuid := dayora_internal.platform_session();
    called text := nullif(left(btrim(p_name), 80), '');
    given text := nullif(left(btrim(p_label), 80), '');
    system text := nullif(left(btrim(p_os), 40), '');
    origin text := dayora_internal.request_country();
    digest bytea;
    first uuid;
begin
    if here is null or dayora_internal.admitted(owner) is distinct from true then
        return '{"status":"auth_required"}';
    end if;
    insert into dayora_internal.account_sessions as r
        (account_id, session_id, device_id, name, kind, os, app, label, country)
    values (
        owner, here, p_device, called,
        case when p_kind in ('phone', 'tablet') then p_kind else 'other' end,
        system, nullif(left(btrim(p_app), 40), ''), given, origin
    )
    on conflict (account_id, session_id) do update set
        device_id = excluded.device_id, name = excluded.name, kind = excluded.kind,
        os = excluded.os, app = excluded.app, seen_at = excluded.seen_at,
        label = excluded.label,
        -- Where it signed in, not where it is now.
        country = coalesce(r.country, excluded.country)
    where r.revoked_at is null;

    if char_length(p_proof) between 32 and 128 then
        digest := sha256(convert_to(owner::text || ':' || p_proof, 'UTF8'));
        insert into dayora_internal.account_devices as d (account_id, proof, session_id)
        values (owner, digest, here)
        on conflict (account_id, proof) do update set seen_at = excluded.seen_at
        returning d.session_id into first;
    end if;
    if first <> here then
        delete from dayora_internal.sign_in_notices n
        where n.session_id = here and n.account_id = owner and n.sent_at is null;
    else
        update dayora_internal.sign_in_notices n
        set announced = true, name = called, label = given, os = system,
            country = coalesce(n.country, origin)
        where n.session_id = here and n.account_id = owner and n.sent_at is null;
    end if;

    -- Forgets sessions that no longer exist. An ended one is kept for a while, so
    -- that its device can still be told the reason.
    delete from dayora_internal.account_sessions r
    where r.account_id = owner
      and (r.revoked_at is null or r.revoked_at < statement_timestamp() - interval '30 days')
      and not exists (
          select 1 from dayora_internal.platform_sessions(owner) s
          where s.session_id = r.session_id
      );
    delete from dayora_internal.sign_in_notices n
    where n.account_id = owner and n.signed_in_at < statement_timestamp() - interval '30 days';
    return '{"status":"accepted"}';
end;
$$;

create function dayora_internal.platform_session_reason()
returns text language sql stable security definer set search_path = '' as $$
    select r.reason from dayora_internal.account_sessions r
    where r.account_id = auth.uid() and r.revoked_at is not null
      and r.session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
$$;
revoke execute on function dayora_internal.platform_session_reason()
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.platform_session_reason() to dayora_rpc;

create or replace function dayora_api.session_state()
returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_strip_nulls(jsonb_build_object(
        'status', dayora_internal.platform_session_state(),
        'reason', dayora_internal.platform_session_reason()
    ))
$$;

create or replace function dayora_api.list_sessions()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    owner uuid := dayora_internal.actor();
    here uuid := dayora_internal.platform_session();
begin
    if dayora_internal.admitted(owner) is distinct from true then
        return '{"status":"auth_required"}';
    end if;
    return jsonb_build_object('status', 'accepted', 'sessions', coalesce((
        select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
            'id', s.session_id, 'current', s.session_id is not distinct from here,
            'signed_in_at', s.signed_in_at,
            'last_active_at', greatest(s.refreshed_at, r.seen_at),
            'device', r.device_id, 'name', r.name, 'label', r.label, 'kind', r.kind,
            'os', r.os, 'app', r.app, 'country', r.country
        )) order by (s.session_id is not distinct from here) desc,
            greatest(s.refreshed_at, r.seen_at) desc)
        from dayora_internal.platform_sessions(owner) s
        left join dayora_internal.account_sessions r
            on r.account_id = owner and r.session_id = s.session_id
        where r.revoked_at is null
    ), '[]'::jsonb));
end;
$$;

-- For the sender of the emails only. A row is lent for some minutes, so two runs
-- never send the same one, and a failed one is tried up to five times.
create function dayora_internal.notice_recipient(p_account uuid)
returns table (email text, display_name text)
language sql stable security definer set search_path = '' as $$
    select u.email::text, p.display_name
    from auth.users u
    left join dayora_domain.profiles p on p.account_id = u.id
    where u.id = p_account and u.email_confirmed_at is not null and u.deleted_at is null
$$;
create function dayora_internal.due_sign_in_notices()
returns setof uuid language sql stable security definer set search_path = '' as $$
    select n.session_id from dayora_internal.sign_in_notices n
    where n.sent_at is null and n.attempts < 5
      and n.signed_in_at > statement_timestamp() - interval '24 hours'
      -- The app names its device right after signing in. Without it, no longer than this.
      and (n.announced or n.signed_in_at < statement_timestamp() - interval '2 minutes')
      and (n.claimed_at is null
           or n.claimed_at < statement_timestamp() - make_interval(mins => 5 * n.attempts))
      -- Somebody who signs in again and again must not use up all emails.
      and (select count(*) from dayora_internal.sign_in_notices o
           where o.account_id = n.account_id
             and o.sent_at > statement_timestamp() - interval '24 hours') < 10
    order by n.signed_in_at
$$;
revoke execute on function dayora_internal.notice_recipient(uuid), dayora_internal.due_sign_in_notices()
    from public, anon, authenticated, service_role;
grant execute on function dayora_internal.notice_recipient(uuid), dayora_internal.due_sign_in_notices()
    to dayora_worker;

create function dayora_api.sign_in_notices_claim()
returns jsonb language sql volatile security definer set search_path = '' as $$
    with lent as (
        select n.session_id from dayora_internal.sign_in_notices n
        where n.session_id in (select d from dayora_internal.due_sign_in_notices() d limit 10)
        for update skip locked
    ), taken as (
        update dayora_internal.sign_in_notices n
        set attempts = n.attempts + 1, claimed_at = statement_timestamp()
        from lent where n.session_id = lent.session_id
        returning n.*
    )
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', t.session_id, 'email', r.email, 'account', r.display_name,
        'name', t.name, 'label', t.label, 'os', t.os, 'country', t.country,
        'at', t.signed_in_at
    )), '[]'::jsonb)
    from taken t cross join lateral dayora_internal.notice_recipient(t.account_id) r
$$;
create function dayora_api.sign_in_notice_sent(p_id uuid)
returns jsonb language sql volatile security definer set search_path = '' as $$
    with done as (
        update dayora_internal.sign_in_notices n set sent_at = statement_timestamp()
        where n.session_id = p_id and n.sent_at is null and n.attempts > 0
        returning 1
    )
    select jsonb_build_object('status', case when exists (select 1 from done) then 'accepted' else 'unknown' end)
$$;

grant create on schema dayora_api to dayora_rpc, dayora_worker;
alter function dayora_api.register_session(uuid, text, text, text, text, text, text) owner to dayora_rpc;
alter function dayora_api.sign_in_notices_claim() owner to dayora_worker;
alter function dayora_api.sign_in_notice_sent(uuid) owner to dayora_worker;
revoke create on schema dayora_api from dayora_rpc, dayora_worker;
revoke execute on function dayora_api.register_session(uuid, text, text, text, text, text, text),
    dayora_api.sign_in_notices_claim(), dayora_api.sign_in_notice_sent(uuid)
    from public, anon, authenticated, service_role;
grant execute on function dayora_api.register_session(uuid, text, text, text, text, text, text) to authenticated;
grant execute on function dayora_api.sign_in_notices_claim(), dayora_api.sign_in_notice_sent(uuid) to service_role;

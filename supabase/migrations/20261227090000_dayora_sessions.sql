-- Names the signed-in devices of an account and lets it end one of them.
--
-- Supabase Auth has no supported call that ends one other session by its id, and
-- its tables are never written here. An ended session is recorded in Dayora's own
-- table and refused by the check that every Dayora function and policy already
-- uses. The refused device then ends its Auth session itself with its own token.
create table dayora_internal.account_sessions (
    account_id uuid not null references dayora_internal.account_sync_heads on delete cascade,
    session_id uuid not null,
    device_id uuid,
    name text check (char_length(name) <= 80),
    kind text not null default 'other' check (kind in ('phone', 'tablet', 'other')),
    os text check (char_length(os) <= 40),
    app text check (char_length(app) <= 40),
    seen_at timestamptz not null default statement_timestamp(),
    revoked_at timestamptz,
    primary key (account_id, session_id)
);
alter table dayora_internal.account_sessions enable row level security;
alter table dayora_internal.account_sessions force row level security;
revoke all on dayora_internal.account_sessions from public, anon, authenticated, service_role;
grant select, insert, update, delete on dayora_internal.account_sessions to dayora_rpc;
create policy rpc_scope on dayora_internal.account_sessions to dayora_rpc
    using (account_id = dayora_internal.actor() and dayora_internal.admitted(account_id))
    with check (account_id = dayora_internal.actor() and dayora_internal.admitted(account_id));

-- Private bridges in the manner of 20261220094419. They read, never write, the
-- Auth schema and answer only about the caller's own token and account.
create function dayora_internal.platform_session()
returns uuid language sql stable security definer set search_path = ''
return nullif(auth.jwt() ->> 'session_id', '')::uuid;

create function dayora_internal.platform_sessions(p_account uuid)
returns table (session_id uuid, signed_in_at timestamptz, refreshed_at timestamptz)
language sql stable security definer set search_path = '' as $$
    select s.id, s.created_at, greatest(s.created_at, s.refreshed_at at time zone 'UTC')
    from auth.sessions s
    where s.user_id = p_account and p_account = auth.uid()
      and (s.not_after is null or s.not_after > statement_timestamp())
$$;

create function dayora_internal.platform_session_state()
returns text language sql stable security definer set search_path = '' as $$
    select case
        when exists (
            select 1 from dayora_internal.account_sessions r
            where r.account_id = auth.uid() and r.revoked_at is not null
              and r.session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
        ) then 'revoked'
        when exists (
            select 1 from auth.sessions s
            where s.user_id = auth.uid()
              and s.id = nullif(auth.jwt() ->> 'session_id', '')::uuid
        ) then 'active'
        else 'ended'
    end
$$;

-- Methods of the caller's sign-in with their time. Refreshing a token keeps both.
create function dayora_internal.platform_sign_ins()
returns table (method text, signed_in timestamptz)
language sql stable security definer set search_path = '' as $$
    select entry ->> 'method',
        case when entry ->> 'timestamp' ~ '^[0-9]{1,12}$'
            then to_timestamp((entry ->> 'timestamp')::bigint) end
    from jsonb_array_elements(
        case when jsonb_typeof(auth.jwt() -> 'amr') = 'array'
            then auth.jwt() -> 'amr' else '[]'::jsonb end
    ) as claims(entry)
$$;

-- A code from a recovery email only allows choosing a new password. Supabase
-- Auth marks its session like the one of the registration code, 'otp'. Only the
-- registration code confirms the address at that same moment.
create function dayora_internal.platform_full_sign_in()
returns boolean language sql stable security definer set search_path = '' as $$
    select coalesce(bool_or(
        c.method in ('password', 'oauth') or exists (
            select 1 from auth.users u
            where u.id = auth.uid() and c.signed_in
                between u.email_confirmed_at - interval '5 seconds'
                    and u.email_confirmed_at + interval '5 seconds'
        )
    ), false)
    from dayora_internal.platform_sign_ins() c
$$;

-- Signed in within five minutes, as for account deletion: with the password, or
-- with the provider when the account never had a password.
create function dayora_internal.platform_recent_sign_in()
returns boolean language sql stable security definer set search_path = '' as $$
    select coalesce(bool_or(
        c.signed_in between statement_timestamp() - interval '5 minutes'
            and statement_timestamp() + interval '30 seconds'
        and (c.method = 'password' or c.method = 'oauth' and not exists (
            select 1 from auth.identities i
            where i.user_id = auth.uid() and i.provider = 'email'
        ))
    ), false)
    from dayora_internal.platform_sign_ins() c
$$;

revoke execute on function dayora_internal.platform_session(),
    dayora_internal.platform_sessions(uuid), dayora_internal.platform_session_state(),
    dayora_internal.platform_sign_ins(), dayora_internal.platform_full_sign_in(),
    dayora_internal.platform_recent_sign_in() from public, anon, authenticated, service_role;
grant execute on function dayora_internal.platform_session(),
    dayora_internal.platform_sessions(uuid), dayora_internal.platform_session_state(),
    dayora_internal.platform_recent_sign_in() to dayora_rpc;

-- Same checks as before, and the session of the token must still exist and must
-- not have been ended. An access token alone stays valid for up to its lifetime.
-- A session that only proves a recovery is refused as well.
create or replace function dayora_internal.platform_verified_self(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return p_account is not null and p_account = auth.uid() and exists (
    select 1 from auth.users u
    where u.id = p_account and u.email_confirmed_at is not null and
          u.deleted_at is null and not u.is_anonymous and
          (u.banned_until is null or u.banned_until <= statement_timestamp())
) and (
    nullif(auth.jwt() ->> 'session_id', '') is null or (
        exists (
            select 1 from auth.sessions s
            where s.id = nullif(auth.jwt() ->> 'session_id', '')::uuid
              and s.user_id = p_account
        ) and not exists (
            select 1 from dayora_internal.account_sessions r
            where r.account_id = p_account and r.revoked_at is not null
              and r.session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
        ) and dayora_internal.platform_full_sign_in()
    )
);

create function dayora_api.register_session(
    p_device uuid default null, p_name text default null, p_kind text default null,
    p_os text default null, p_app text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    owner uuid := dayora_internal.actor();
    here uuid := dayora_internal.platform_session();
begin
    if here is null or dayora_internal.admitted(owner) is distinct from true then
        return '{"status":"auth_required"}';
    end if;
    insert into dayora_internal.account_sessions as r
        (account_id, session_id, device_id, name, kind, os, app)
    values (
        owner, here, p_device, nullif(left(btrim(p_name), 80), ''),
        case when p_kind in ('phone', 'tablet') then p_kind else 'other' end,
        nullif(left(btrim(p_os), 40), ''), nullif(left(btrim(p_app), 40), '')
    )
    on conflict (account_id, session_id) do update set
        device_id = excluded.device_id, name = excluded.name, kind = excluded.kind,
        os = excluded.os, app = excluded.app, seen_at = excluded.seen_at
    where r.revoked_at is null;
    -- Forgets sessions that no longer exist. An ended one is kept for a while, so
    -- that its device can still be told the reason.
    delete from dayora_internal.account_sessions r
    where r.account_id = owner
      and (r.revoked_at is null or r.revoked_at < statement_timestamp() - interval '30 days')
      and not exists (
          select 1 from dayora_internal.platform_sessions(owner) s
          where s.session_id = r.session_id
      );
    return '{"status":"accepted"}';
end;
$$;

create function dayora_api.session_state()
returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object('status', dayora_internal.platform_session_state())
$$;

create function dayora_api.list_sessions()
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
            'device', r.device_id, 'name', r.name, 'kind', r.kind,
            'os', r.os, 'app', r.app
        )) order by (s.session_id is not distinct from here) desc,
            greatest(s.refreshed_at, r.seen_at) desc)
        from dayora_internal.platform_sessions(owner) s
        left join dayora_internal.account_sessions r
            on r.account_id = owner and r.session_id = s.session_id
        where r.revoked_at is null
    ), '[]'::jsonb));
end;
$$;

create function dayora_api.revoke_session(p_session uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    owner uuid := dayora_internal.actor();
    here uuid := dayora_internal.platform_session();
begin
    if here is null or dayora_internal.admitted(owner) is distinct from true then
        return '{"status":"auth_required"}';
    end if;
    if p_session is null or p_session = here then
        return '{"status":"rejected"}';
    end if;
    if not dayora_internal.platform_recent_sign_in() then
        return '{"status":"recent_auth_required"}';
    end if;
    -- The same answer for an unknown session and one of another account.
    if not exists (
        select 1 from dayora_internal.platform_sessions(owner) s where s.session_id = p_session
    ) then
        return '{"status":"not_found"}';
    end if;
    insert into dayora_internal.account_sessions as r (account_id, session_id, revoked_at)
    values (owner, p_session, statement_timestamp())
    on conflict (account_id, session_id) do update
        set revoked_at = coalesce(r.revoked_at, excluded.revoked_at);
    return '{"status":"accepted"}';
end;
$$;

create function dayora_api.revoke_other_sessions()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    owner uuid := dayora_internal.actor();
    here uuid := dayora_internal.platform_session();
begin
    if here is null or dayora_internal.admitted(owner) is distinct from true then
        return '{"status":"auth_required"}';
    end if;
    insert into dayora_internal.account_sessions as r (account_id, session_id, revoked_at)
    select owner, s.session_id, statement_timestamp()
    from dayora_internal.platform_sessions(owner) s where s.session_id <> here
    on conflict (account_id, session_id) do update
        set revoked_at = coalesce(r.revoked_at, excluded.revoked_at);
    return '{"status":"accepted"}';
end;
$$;

grant create on schema dayora_api to dayora_rpc;
alter function dayora_api.register_session(uuid, text, text, text, text) owner to dayora_rpc;
alter function dayora_api.session_state() owner to dayora_rpc;
alter function dayora_api.list_sessions() owner to dayora_rpc;
alter function dayora_api.revoke_session(uuid) owner to dayora_rpc;
alter function dayora_api.revoke_other_sessions() owner to dayora_rpc;
revoke create on schema dayora_api from dayora_rpc;
revoke execute on function dayora_api.register_session(uuid, text, text, text, text),
    dayora_api.session_state(), dayora_api.list_sessions(), dayora_api.revoke_session(uuid),
    dayora_api.revoke_other_sessions() from public, anon, authenticated, service_role;
grant execute on function dayora_api.register_session(uuid, text, text, text, text),
    dayora_api.session_state(), dayora_api.list_sessions(), dayora_api.revoke_session(uuid),
    dayora_api.revoke_other_sessions() to authenticated;

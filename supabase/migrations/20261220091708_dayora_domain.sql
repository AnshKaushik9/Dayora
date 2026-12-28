-- Dayora database objects. API exposure is configured separately.
create schema dayora_domain;
create schema dayora_internal;
create schema dayora_api;

create role dayora_rpc nologin noinherit nobypassrls;
create role dayora_gate nologin noinherit nobypassrls;
create role dayora_worker nologin noinherit nobypassrls;
grant dayora_rpc, dayora_gate, dayora_worker to postgres;
revoke all on schema dayora_domain, dayora_internal, dayora_api from public, anon, authenticated, service_role;
alter default privileges in schema dayora_domain revoke execute on functions from public;
alter default privileges in schema dayora_internal revoke execute on functions from public;
alter default privileges in schema dayora_api revoke execute on functions from public;
grant usage on schema dayora_domain, dayora_internal to dayora_rpc, dayora_worker;
grant usage on schema dayora_api to authenticated, service_role;
grant usage on schema dayora_internal to dayora_gate;
grant usage on schema auth to dayora_rpc, dayora_gate, dayora_worker;
grant execute on function auth.uid() to dayora_rpc, dayora_gate;
grant select (id, email_confirmed_at, banned_until, deleted_at, is_anonymous) on auth.users to dayora_gate;

create table dayora_domain.profiles (
    account_id uuid primary key references auth.users(id) on delete restrict,
    display_name text check (char_length(display_name) <= 120),
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp()
);
create table dayora_domain.user_preferences (
    account_id uuid primary key references auth.users(id) on delete restrict,
    appearance text not null default 'follow_system' check (appearance in (
        'follow_system', 'system_light', 'system_dark', 'raspberry_mint',
        'laser_lemon_night_shift', 'indigo_mango'
    )),
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp()
);
create table dayora_domain.notes (
    account_id uuid not null references auth.users(id) on delete restrict,
    note_id uuid not null,
    kind text not null default 'text' check (kind in ('text', 'checklist')),
    title text not null default '' check (char_length(title) <= 500),
    body text not null default '' check (char_length(body) <= 100000),
    color_id text not null default 'plain' check (color_id in (
        'plain', 'blue', 'green', 'yellow', 'lavender', 'pink', 'peach', 'gray'
    )),
    pinned boolean not null default false,
    archived_at timestamptz,
    trashed_at timestamptz,
    purge_after timestamptz,
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp(),
    primary key (account_id, note_id),
    check (kind = 'text' or body = ''),
    check ((trashed_at is null and purge_after is null) or
           (trashed_at is not null and purge_after is not null and
            purge_after = trashed_at + interval '720 hours'))
);
create table dayora_domain.checklist_items (
    account_id uuid not null,
    item_id uuid not null,
    note_id uuid not null,
    content text not null default '' check (char_length(content) <= 2000),
    completed boolean not null default false,
    position bigint not null check (position >= 0),
    removed_at timestamptz,
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp(),
    primary key (account_id, item_id),
    foreign key (account_id, note_id) references dayora_domain.notes on delete cascade,
    check (removed_at is null or content = '')
);
create table dayora_domain.labels (
    account_id uuid not null references auth.users(id) on delete restrict,
    label_id uuid not null,
    name text not null check (char_length(name) <= 80),
    name_key text collate "C" not null,
    removed_at timestamptz,
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp(),
    primary key (account_id, label_id),
    check ((removed_at is null and name <> '' and name_key <> '') or
           (removed_at is not null and name = '' and name_key = ''))
);
create table dayora_domain.note_labels (
    account_id uuid not null,
    note_id uuid not null,
    label_id uuid not null,
    linked boolean not null default true,
    version bigint not null default 1 check (version > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp(),
    primary key (account_id, note_id, label_id),
    foreign key (account_id, note_id) references dayora_domain.notes on delete cascade,
    foreign key (account_id, label_id) references dayora_domain.labels on delete cascade
);
create index notes_active on dayora_domain.notes (account_id, pinned desc, updated_at desc, note_id)
    where archived_at is null and trashed_at is null;
create index notes_archive on dayora_domain.notes (account_id, archived_at desc, note_id)
    where archived_at is not null and trashed_at is null;
create index notes_trash on dayora_domain.notes (account_id, purge_after, note_id)
    where trashed_at is not null;
create index notes_purge on dayora_domain.notes (purge_after, account_id, note_id)
    where purge_after is not null;
create index checklist_parent on dayora_domain.checklist_items
    (account_id, note_id, removed_at, position, item_id);
create unique index labels_live_name on dayora_domain.labels (account_id, name_key)
    where removed_at is null;
create index labels_live_list on dayora_domain.labels (account_id, name, label_id)
    where removed_at is null;
create index note_labels_membership on dayora_domain.note_labels (account_id, label_id, linked, note_id);

create table dayora_internal.account_sync_heads (
    account_id uuid primary key references auth.users(id) on delete cascade,
    status text not null default 'active' check (status in ('active', 'deleting')),
    head bigint not null default 0 check (head >= 0),
    low_watermark bigint not null default 0 check (low_watermark between 0 and head),
    epoch bigint not null default 1 check (epoch > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp()
);
create table dayora_internal.sync_changes (
    account_id uuid not null references dayora_internal.account_sync_heads on delete cascade,
    change_seq bigint not null check (change_seq > 0),
    affected_keys jsonb not null check (jsonb_typeof(affected_keys) = 'array'),
    recorded_at timestamptz not null default statement_timestamp(),
    primary key (account_id, change_seq)
);
create table dayora_internal.sync_receipts (
    account_id uuid not null references dayora_internal.account_sync_heads on delete cascade,
    op_id uuid not null,
    epoch bigint not null check (epoch > 0),
    request_fingerprint bytea not null check (octet_length(request_fingerprint) = 32),
    result jsonb not null check (result->>'status' in (
        'accepted', 'conflict', 'terminal', 'rejected', 'stale_epoch'
    )),
    created_at timestamptz not null default statement_timestamp(),
    primary key (account_id, op_id)
);
create index receipts_age on dayora_internal.sync_receipts (account_id, created_at);
create table dayora_internal.retired_entities (
    account_id uuid not null references dayora_internal.account_sync_heads on delete cascade,
    entity_type text not null check (entity_type in ('note', 'item', 'label')),
    entity_id uuid not null,
    final_version bigint not null check (final_version > 0),
    retired_at timestamptz not null,
    change_seq bigint not null check (change_seq > 0),
    primary key (account_id, entity_type, entity_id)
);
create table dayora_internal.account_deletion_jobs (
    account_id uuid not null,
    request_id uuid not null,
    status text not null check (status in ('fenced', 'data_cleared', 'completed')),
    status_capability_digest bytea not null check (octet_length(status_capability_digest) = 32),
    capability_expires_at timestamptz not null,
    revision bigint not null default 1 check (revision > 0),
    created_at timestamptz not null default statement_timestamp(),
    updated_at timestamptz not null default statement_timestamp(),
    completed_at timestamptz,
    last_error_code text check (last_error_code in ('retry_cleanup', 'retry_auth')),
    primary key (account_id, request_id),
    check ((completed_at is not null) = (status = 'completed'))
);
create unique index deletion_one_open on dayora_internal.account_deletion_jobs (account_id)
    where status <> 'completed';

create function dayora_internal.fixed_ownership()
returns trigger language plpgsql set search_path = '' as $$
begin
    if new.account_id is distinct from old.account_id then
        raise exception 'immutable account owner' using errcode = '23514';
    end if;
    return new;
end;
$$;

do $$
declare relation regclass;
begin
    for relation in
        select c.oid::regclass from pg_catalog.pg_class c
        join pg_catalog.pg_namespace n on n.oid = c.relnamespace
        where n.nspname in ('dayora_domain', 'dayora_internal') and c.relkind = 'r'
    loop
        execute pg_catalog.format('alter table %s enable row level security', relation);
        execute pg_catalog.format('alter table %s force row level security', relation);
        execute pg_catalog.format('create trigger fixed_ownership before update on %s for each row execute function dayora_internal.fixed_ownership()', relation);
    end loop;
end;
$$;
revoke execute on function dayora_internal.fixed_ownership() from public, anon, authenticated, service_role;

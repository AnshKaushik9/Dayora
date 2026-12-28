-- Supabase-managed RLS on auth.users remains intact. These private bridges
-- only answer verified-self and Auth UUID existence. They never return Auth rows.
create function dayora_internal.platform_verified_self(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return p_account is not null and p_account = auth.uid() and exists (
    select 1 from auth.users u
    where u.id = p_account and u.email_confirmed_at is not null and
          u.deleted_at is null and not u.is_anonymous and
          (u.banned_until is null or u.banned_until <= statement_timestamp())
);

create function dayora_internal.platform_auth_exists(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return exists (select 1 from auth.users where id=p_account);

revoke execute on function dayora_internal.platform_verified_self(uuid),
    dayora_internal.platform_auth_exists(uuid) from public,anon,authenticated,service_role;
grant execute on function dayora_internal.platform_verified_self(uuid),
    dayora_internal.platform_auth_exists(uuid) to dayora_gate;

create or replace function dayora_internal.verified(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return dayora_internal.platform_verified_self(p_account);

create or replace function dayora_internal.auth_user_exists(p_account uuid)
returns boolean language sql stable security definer set search_path = ''
return dayora_internal.platform_auth_exists(p_account);

revoke select (id, email_confirmed_at, banned_until, deleted_at, is_anonymous)
    on auth.users from dayora_gate;

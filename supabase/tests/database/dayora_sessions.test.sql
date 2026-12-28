begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

-- A: password. B: another account. C: Google only.
insert into auth.users(id,email,email_confirmed_at)
select ('91000000-0000-4000-8000-00000000000'||n)::uuid,'session-'||n||'@example.invalid',now()-interval '1 day'
from generate_series(1,3) n;
insert into auth.identities(id,user_id,provider_id,provider,identity_data)
select gen_random_uuid(),id,id::text,case when email like 'session-3%' then 'google' else 'email' end,
    jsonb_build_object('sub',id) from auth.users where email like 'session-_@example.invalid';
insert into auth.sessions(id,user_id,created_at,updated_at)
select ('92000000-0000-4000-8000-00000000000'||n)::uuid,
    ('91000000-0000-4000-8000-00000000000'||(array[1,1,2,3,1])[n])::uuid,now(),now()
from generate_series(1,5) n;

create function pg_temp.act(account integer,session integer,method text,age integer default 0)
returns void language sql as $$
    select set_config('request.jwt.claims',jsonb_build_object(
        'sub','91000000-0000-4000-8000-00000000000'||account,'role','authenticated',
        'session_id','92000000-0000-4000-8000-00000000000'||session,
        'amr',jsonb_build_array(jsonb_build_object('method',method,
            'timestamp',extract(epoch from now())::bigint-age)))::text,true)
$$;
create function pg_temp.sid(n integer) returns uuid language sql as $$
    select ('92000000-0000-4000-8000-00000000000'||n)::uuid
$$;

set local role authenticated;
select pg_temp.act(1,1,'password');
select is(dayora_api.establish_account()->>'status','accepted','A opens with a password');
select is(dayora_api.register_session('93000000-0000-4000-8000-000000000001','Phone','phone','Android 16','0.1')->>'status','accepted','device is named');
select is(jsonb_array_length(dayora_api.list_sessions()->'sessions'),3,'A sees its own three sessions');
select is(dayora_api.list_sessions()->'sessions'->0->>'current','true','this device comes first');
select is(dayora_api.list_sessions()->'sessions'->0->>'name','Phone','with its name');
select is(dayora_api.revoke_session(pg_temp.sid(1))->>'status','rejected','own session is not ended here');
select is(dayora_api.revoke_session(pg_temp.sid(3))->>'status','not_found','a session of another account is unknown');
select is(dayora_api.revoke_session(gen_random_uuid())->>'status','not_found','so is one that never existed');
select pg_temp.act(1,1,'password',400);
select is(dayora_api.revoke_session(pg_temp.sid(2))->>'status','recent_auth_required','an old password sign-in is not enough');
select pg_temp.act(1,1,'oauth');
select is(dayora_api.revoke_session(pg_temp.sid(2))->>'status','recent_auth_required','an account with a password needs the password');
select pg_temp.act(1,2,'password');
select is(dayora_api.sync_state()->>'status','accepted','second device reads');
select pg_temp.act(1,1,'password');
select is(dayora_api.revoke_session(pg_temp.sid(2))->>'status','accepted','second device is ended');

-- Every function an account can call refuses the ended session.
select pg_temp.act(1,2,'password');
select is(dayora_api.session_state()->>'status','revoked','it is told the reason');
select is(dayora_api.sync_state()->>'status','auth_required','no sync state');
select is(dayora_api.establish_account()->>'status','auth_required','no admission');
select is(dayora_api.register_session()->>'status','auth_required','no registration');
select is(dayora_api.list_sessions()->>'status','auth_required','no session list');
select is(dayora_api.revoke_session(pg_temp.sid(1))->>'status','auth_required','cannot end others');
select is(dayora_api.revoke_other_sessions()->>'status','auth_required','cannot end all others');
select is(dayora_api.get_entity('profile','91000000-0000-4000-8000-000000000001')->>'status','auth_required','no entity');
select is(dayora_api.pull('91000000-0000-4000-8000-000000000001',1,0)->>'status','auth_required','no changes');
select is(dayora_api.snapshot_page('91000000-0000-4000-8000-000000000001',1,0,'note')->>'status','auth_required','no snapshot');
select is(dayora_api.note_children(gen_random_uuid(),'checklist_item',1)->>'status','auth_required','no children');
select is(dayora_api.mutate(gen_random_uuid(),1,'note.create',gen_random_uuid(),null,null,'{"title":"x"}')->>'status','auth_required','no writes');
reset role;
select set_eq($$select p.proname::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='dayora_api' and has_function_privilege('authenticated',p.oid,'execute')$$,
    array['session_state','sync_state','establish_account','register_session','list_sessions','revoke_session',
        'revoke_other_sessions','get_entity','pull','snapshot_page','note_children','mutate'],
    'the list above names every function an account can call');
select is((select count(*)::integer from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('dayora_domain','dayora_internal') and c.relkind='r'
      and not (c.relrowsecurity and c.relforcerowsecurity)),0,'row security is forced on every table');
select is((select count(*)::integer from pg_class c join pg_namespace n on n.oid=c.relnamespace,
    unnest(array['anon','authenticated']) r
    where n.nspname in ('dayora_domain','dayora_internal') and c.relkind='r'
      and has_table_privilege(r,c.oid,'select,insert,update,delete')),0,'no client reaches a table directly');
set local role authenticated;

-- Registering again must not bring it back, and a session unknown to Auth is refused.
select pg_temp.act(1,1,'password');
select is(jsonb_array_length(dayora_api.list_sessions()->'sessions'),2,'the ended device is gone from the list');
select pg_temp.act(1,9,'password');
select is(dayora_api.sync_state()->>'status','auth_required','a session Auth does not know is refused');
select is(dayora_api.session_state()->>'status','ended','and reported as ended');
select pg_temp.act(1,3,'password');
select is(dayora_api.sync_state()->>'status','auth_required','a session of another account is refused');

-- A recovery code opens nothing, the registration code does.
select pg_temp.act(1,5,'otp');
select is(dayora_api.sync_state()->>'status','auth_required','a recovery code gives no data');
select is(dayora_api.establish_account()->>'status','auth_required','and no admission');
select is(dayora_api.revoke_other_sessions()->>'status','auth_required','and ends no session');
select pg_temp.act(1,5,'otp',86400);
select is(dayora_api.sync_state()->>'status','accepted','the code that confirmed the address signs in');
select pg_temp.act(1,5,'recovery');
select is(dayora_api.sync_state()->>'status','auth_required','a recovery link gives no data');

select pg_temp.act(1,1,'password');
select is(dayora_api.revoke_other_sessions()->>'status','accepted','all others are ended');
select pg_temp.act(1,5,'otp',86400);
select is(dayora_api.session_state()->>'status','revoked','including the third');
select pg_temp.act(2,3,'password');
select is(dayora_api.establish_account()->>'status','accepted','B is not affected');
select is(jsonb_array_length(dayora_api.list_sessions()->'sessions'),1,'and sees only its own session');

-- An account without a password confirms with its provider.
select pg_temp.act(3,4,'oauth',400);
select is(dayora_api.establish_account()->>'status','accepted','C opens with Google');
select is(dayora_api.revoke_session(gen_random_uuid())->>'status','recent_auth_required','an old Google sign-in is not enough');
select pg_temp.act(3,4,'oauth');
select is(dayora_api.revoke_session(gen_random_uuid())->>'status','not_found','a recent one is');

reset role;
select * from finish();
rollback;

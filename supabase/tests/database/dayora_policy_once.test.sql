begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

-- Two accounts, two sessions of the first one.
insert into auth.users(id,email,email_confirmed_at)
select ('94000000-0000-4000-8000-00000000000'||n)::uuid,'once-'||n||'@example.invalid',now()-interval '1 day'
from generate_series(1,2) n;
insert into auth.sessions(id,user_id,created_at,updated_at)
select ('95000000-0000-4000-8000-00000000000'||n)::uuid,
    ('94000000-0000-4000-8000-00000000000'||(array[1,1,2])[n])::uuid,now(),now()
from generate_series(1,3) n;
create function pg_temp.act(account integer,session integer) returns text language sql as $$
    select set_config('request.jwt.claims',jsonb_build_object(
        'sub','94000000-0000-4000-8000-00000000000'||account,'role','authenticated',
        'session_id','95000000-0000-4000-8000-00000000000'||session,
        'amr',jsonb_build_array(jsonb_build_object('method','password',
            'timestamp',extract(epoch from now())::bigint)))::text,true)
$$;
create function pg_temp.id(n integer) returns uuid language sql as $$
    select ('96000000-0000-4000-8000-00000000000'||n)::uuid
$$;

select is((select count(*)::integer from pg_policies where policyname='rpc_scope'),13,'thirteen tables belong to an account');
select is((select count(*)::integer from pg_policies where policyname='rpc_scope' and qual=with_check
    and qual like '%(account_id = ( SELECT dayora_internal.actor()%' and qual like '%( SELECT dayora_internal.admitted(dayora_internal.actor())%'),
    13,'all have the same rule for reading and writing');

set local role authenticated;
select pg_temp.act(1,1);
select is(dayora_api.establish_account()->>'status','accepted','A opens');
select is(dayora_api.mutate(pg_temp.id(1),1,'note.create',pg_temp.id(2),null,null,'{"kind":"text","title":"A"}')->>'status','accepted','A writes');
select pg_temp.act(2,3);
select is(dayora_api.establish_account()->>'status','accepted','B opens');
select is(dayora_api.mutate(pg_temp.id(3),1,'note.create',pg_temp.id(4),null,null,'{"kind":"text","title":"B"}')->>'status','accepted','B writes');
reset role;

-- The policies alone, without the checks of the functions.
grant usage on schema extensions to dayora_rpc;
grant dayora_rpc to postgres;
set local role dayora_rpc;
select pg_temp.act(1,1);
select results_eq('select note_id from dayora_domain.notes',array[pg_temp.id(2)],'A sees only its note');
select is((select count(*)::integer from dayora_domain.profiles),1,'and only its profile');
select throws_ok(format('insert into dayora_domain.notes(account_id,note_id) values (%L,%L)',
    '94000000-0000-4000-8000-000000000002',pg_temp.id(5)),'42501',null,'A cannot write for B');
with moved as (update dayora_domain.notes set title='x' where note_id=pg_temp.id(4) returning 1)
    select is((select count(*)::integer from moved),0,'A cannot change the note of B');
select throws_ok(format('update dayora_domain.notes set account_id=%L','94000000-0000-4000-8000-000000000002'),
    '23514',null,'A cannot give its note to B');
select pg_temp.act(2,3);
select results_eq('select note_id from dayora_domain.notes',array[pg_temp.id(4)],'the same connection then serves only B');
select set_config('request.jwt.claims','',true);
select is((select count(*)::integer from dayora_domain.notes),0,'nobody signed in, nothing visible');
select set_config('request.jwt.claims','{"sub":"94000000-0000-4000-8000-000000000001","session_id":"95000000-0000-4000-8000-000000000009"}',true);
select is((select count(*)::integer from dayora_domain.notes),0,'an unknown session sees nothing');

-- Ending a session counts from the next query on.
reset role;
set local role authenticated;
select pg_temp.act(1,1);
select is(dayora_api.revoke_session('95000000-0000-4000-8000-000000000002')->>'status','accepted','A ends its second session');
reset role;
set local role dayora_rpc;
select pg_temp.act(1,2);
select is((select count(*)::integer from dayora_domain.notes),0,'the ended session sees nothing');
select pg_temp.act(1,1);
select is((select count(*)::integer from dayora_domain.notes),1,'the first one still does');
reset role;
update auth.users set banned_until=now()+interval '1 hour' where id='94000000-0000-4000-8000-000000000001';
set local role dayora_rpc;
select is((select count(*)::integer from dayora_domain.notes),0,'a blocked account sees nothing');
reset role;
update dayora_internal.account_sync_heads set status='deleting' where account_id='94000000-0000-4000-8000-000000000002';
set local role dayora_rpc;
select pg_temp.act(2,3);
select is((select count(*)::integer from dayora_domain.notes),0,'an account being deleted sees nothing');
reset role;

select * from finish();
rollback;

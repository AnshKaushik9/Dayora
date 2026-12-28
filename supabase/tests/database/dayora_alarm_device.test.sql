-- One primary alarm device per account, chosen from any signed-in device.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select no_plan();

insert into auth.users(id,email,email_confirmed_at) values
    ('10000000-0000-4000-8000-000000000001','a@example.invalid',now()),
    ('10000000-0000-4000-8000-000000000002','b@example.invalid',now());

create function pg_temp.op(n integer,command text,id uuid,expected bigint,body jsonb)
returns text language sql set search_path='' as $$
    select dayora_api.mutate(('20000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
        1,command,id,null,expected,body)->>'status'
$$;
create function pg_temp.device(n integer) returns uuid language sql immutable set search_path='' as $$
    select ('30000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;
-- The choice of an account, always by the request of the same signed-in user.
create function pg_temp.choose(n integer,expected bigint,device uuid,confirmed boolean default true)
returns text language sql set search_path='' as $$
    select pg_temp.op(n,'assignment.save',auth.uid(),expected,
        jsonb_build_object('device',device,'confirm_transfer',confirmed))
$$;
create function pg_temp.chosen() returns text language sql set search_path='' as $$
    select (value->>'device')||' v'||(value->>'version')
    from (select dayora_api.get_entity('assignment',auth.uid())->'value' as value) r
$$;

set local role authenticated;
set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','B initializes');
select is(pg_temp.op(1,'device.save',pg_temp.device(9),null,'{"active":true}'),'accepted','B registers a device');

set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','A initializes');
select is(pg_temp.op(2,'device.save',pg_temp.device(1),null,'{"active":true}'),'accepted','first device');
select is(pg_temp.op(3,'device.save',pg_temp.device(2),null,
    '{"active":true,"name":"Phone","applied":"0","rings":false,"ready":true}'),'accepted',
    'a device adds its name and what it has carried out');
select is(pg_temp.op(4,'device.save',pg_temp.device(3),null,'{"active":false}'),'accepted','disabled device');
select is(dayora_api.get_entity('device',pg_temp.device(2))->'value'->>'name','Phone',
    'the report is kept for the other devices');

select is(pg_temp.choose(5,null,pg_temp.device(1)),'accepted','the first choice');
select is(pg_temp.choose(6,1,pg_temp.device(2)),'accepted','any device of the account can be chosen');
select is(pg_temp.chosen(),pg_temp.device(2)||' v2','and is the only choice');
select is(pg_temp.choose(7,1,pg_temp.device(1)),'conflict','a choice made without knowing the last one is refused');
select is(pg_temp.choose(8,2,pg_temp.device(1),false),'rejected','a transfer needs the confirmation');
select is(pg_temp.choose(9,2,pg_temp.device(3)),'rejected','a disabled device cannot be chosen');
select is(pg_temp.choose(10,2,pg_temp.device(7)),'rejected','an unknown device cannot be chosen');
select is(pg_temp.choose(11,2,pg_temp.device(9)),'rejected','a device of another account cannot be chosen');
select is(pg_temp.op(12,'assignment.save','10000000-0000-4000-8000-000000000002',null,
    jsonb_build_object('device',pg_temp.device(1),'confirm_transfer',true)),'rejected',
    'A cannot choose for B');
select is(pg_temp.chosen(),pg_temp.device(2)||' v2','refused requests change nothing');
select is(pg_temp.choose(13,2,pg_temp.device(1)),'accepted','and back again');
select is(pg_temp.chosen(),pg_temp.device(1)||' v3','the choice counts its changes');

set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(dayora_api.get_entity('assignment','10000000-0000-4000-8000-000000000001')->>'status','unavailable',
    'B does not see the choice of A');
select is(dayora_api.get_entity('device',pg_temp.device(2))->>'status','unavailable','nor a device of A');

reset role;
select is((select count(*)::integer from dayora_domain.schedule_records where kind='assignment'
    and account_id='10000000-0000-4000-8000-000000000001'),1,'exactly one choice is stored');
select throws_ok($$insert into dayora_domain.schedule_records
    values('10000000-0000-4000-8000-000000000001','assignment',gen_random_uuid(),null,'{}',1,now())$$,
    '23514',null,'the table itself allows no second one');
select * from finish();
rollback;

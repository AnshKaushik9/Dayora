begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

insert into auth.users(id,email,email_confirmed_at) values
    ('81000000-0000-4000-8000-000000000001','reopen-a@example.invalid',now()),
    ('81000000-0000-4000-8000-000000000002','reopen-b@example.invalid',now());
create function pg_temp.op(n integer,command text,id uuid,parent uuid,expected bigint,body jsonb)
returns text language sql set search_path='' as $$
    select dayora_api.mutate(('82000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
        1,command,id,parent,expected,body)->>'status'
$$;
create function pg_temp.event(n integer,expected bigint,body jsonb) returns text language sql as $$
    select pg_temp.op(n,'occurrence.save','83000000-0000-4000-8000-000000000002',
        '83000000-0000-4000-8000-000000000001',expected,body)
$$;
create function pg_temp.stored() returns jsonb language sql set search_path='' as $$
    select dayora_api.get_entity('occurrence','83000000-0000-4000-8000-000000000002',
        '83000000-0000-4000-8000-000000000001')->'value'
$$;

select set_config('request.jwt.claims',
    '{"sub":"81000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select is(dayora_api.establish_account()->>'status','accepted','account opens');
select is(pg_temp.op(1,'schedule.save','83000000-0000-4000-8000-000000000001',null,null,
    '{"type":"reminder","title":"Water","enabled":true,"anchor":"2026-12-26T09:00","zone":"UTC","repeat":"DAILY","days":[]}'),
    'accepted','create reminder');
select is(pg_temp.event(2,null,'{"state":"completed","at":1,"target":1}'),'accepted','complete');
select is(pg_temp.event(3,1,'{"state":"missed","at":2,"target":1}'),'rejected','a late report cannot undo it');
select is(pg_temp.event(4,1,'{"state":"completed","at":2,"target":1,"reopen":true}'),'rejected','reopen needs an open state');
select is(pg_temp.event(5,1,'{"state":"cancelled","at":2,"target":1,"reopen":true}'),'rejected','reopen cannot cancel');
select is(pg_temp.event(6,1,'{"state":"delivered","at":2,"target":1,"reopen":"true"}'),'rejected','reopen must be a boolean');
select is(pg_temp.event(7,8,'{"state":"delivered","at":2,"target":1,"reopen":true}'),'conflict','a stale version conflicts');
select is(pg_temp.stored()->>'state','completed','still completed');
select is(pg_temp.event(8,1,'{"state":"delivered","at":2,"target":1,"reopen":true}'),'accepted','undo');
select is(pg_temp.stored()->>'state','delivered','open again');
select ok(not pg_temp.stored() ? 'reopen','the request flag is not stored');
select is(pg_temp.event(9,2,'{"state":"completed","at":3,"target":1}'),'accepted','complete again');
select is(pg_temp.stored()->>'state','completed','completed again');
-- A reminder that is moved to another date takes its completions back and withdraws them.
select is(pg_temp.op(11,'schedule.save','83000000-0000-4000-8000-000000000001',null,1,
    '{"type":"reminder","title":"Water","enabled":true,"anchor":"2026-12-27T09:00","zone":"UTC","repeat":"DAILY","days":[]}'),
    'accepted','move the reminder');
select is(pg_temp.event(12,3,'{"state":"scheduled","at":4,"target":1,"reopen":true}'),'accepted','take the completion back');
select is(pg_temp.event(13,4,'{"state":"cancelled","at":4,"target":1}'),'accepted','withdraw it');
select is(pg_temp.stored()->>'state','cancelled','no completion is left');
reset role;
select set_config('request.jwt.claims',
    '{"sub":"81000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
select is(dayora_api.establish_account()->>'status','accepted','second account opens');
select is(pg_temp.event(10,null,'{"state":"delivered","at":4,"target":1,"reopen":true}'),'rejected','another account cannot reach it');
reset role;
select ok(not has_function_privilege('authenticated',
    'dayora_internal.apply_operation(uuid,bigint,text,uuid,uuid,bigint,jsonb,timestamptz)','execute'),
    'the internal function stays private');
select * from finish();
rollback;

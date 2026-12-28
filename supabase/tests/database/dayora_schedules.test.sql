begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select no_plan();

insert into auth.users(id,email,email_confirmed_at) values
    ('10000000-0000-4000-8000-000000000001','a@example.invalid',now()),
    ('10000000-0000-4000-8000-000000000002','b@example.invalid',now()),
    ('10000000-0000-4000-8000-000000000003','c@example.invalid',null),
    ('10000000-0000-4000-8000-000000000004','deletion@example.invalid',now());

create function pg_temp.op(n integer,command text,id uuid,parent uuid,
    expected bigint,body jsonb,epoch bigint default 1)
returns jsonb language sql set search_path='' as $$
    select dayora_api.mutate(('20000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
        epoch,command,id,parent,expected,body)
$$;

set local role authenticated;
set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','A initializes');
do $test$
declare
    schedule uuid := gen_random_uuid();
    event_id uuid := gen_random_uuid();
    device uuid := gen_random_uuid();
    definition jsonb := '{"type":"reminder","title":"Test","anchor":"2027-01-31T09:00","zone":"UTC","enabled":true,"repeat":"MONTHLY","days":[]}';
    receipt jsonb;
begin
    receipt := pg_temp.op(1,'schedule.save',schedule,null,null,definition);
    assert receipt->>'status'='accepted';
    assert pg_temp.op(1,'schedule.save',schedule,null,null,definition)=receipt;
    assert pg_temp.op(2,'schedule.save',schedule,null,8,definition)->>'status'='conflict';
    assert pg_temp.op(3,'occurrence.save',event_id,schedule,null,'{"state":"completed"}')->>'status'='accepted';
    assert pg_temp.op(4,'device.save',device,null,null,'{"active":true}')->>'status'='accepted';
    assert pg_temp.op(5,'assignment.save',auth.uid(),null,null,jsonb_build_object('device',device))->>'status'='accepted';
    assert dayora_api.sync_state()->>'head'='5';
    assert jsonb_array_length(dayora_api.snapshot_page(auth.uid(),1,5,'schedule')->'records')=1;
    assert jsonb_array_length(dayora_api.pull(auth.uid(),1,1)->'groups')=4;
    perform set_config('request.jwt.claims','{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
    perform dayora_api.establish_account();
    assert dayora_api.get_entity('schedule',schedule)->>'status'='unavailable';
    assert pg_temp.op(6,'assignment.save',auth.uid(),null,null,jsonb_build_object('device',device))->>'status'='rejected';
    assert pg_temp.op(7,'occurrence.save',event_id,schedule,null,'{"state":"completed"}')->>'status'='rejected';
end;
$test$;
select pass('schedules, receipts, versions, cursor, snapshot, devices and foreign references');
select * from finish();
rollback;

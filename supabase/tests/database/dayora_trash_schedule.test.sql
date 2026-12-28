begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

insert into auth.users(id,email,email_confirmed_at) values
    ('71000000-0000-4000-8000-000000000001','trash-a@example.invalid',now()),
    ('71000000-0000-4000-8000-000000000002','trash-b@example.invalid',now());

create function pg_temp.op(n integer,command text,id uuid,expected bigint,body jsonb)
returns jsonb language sql set search_path='' as $$
    select dayora_api.mutate(('72000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
        1,command,id,null,expected,body)
$$;
create function pg_temp.note(n integer) returns uuid language sql as $$
    select ('73000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;

select set_config('request.jwt.claims',
    '{"sub":"71000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select is(dayora_api.establish_account()->>'status','accepted','first account opens');
select is(pg_temp.op(1,'note.create',pg_temp.note(1),null,'{"kind":"text","title":"Expired","body":""}')->>'status','accepted','create expired');
select is(pg_temp.op(2,'note.create',pg_temp.note(2),null,'{"kind":"text","title":"Recent","body":""}')->>'status','accepted','create recent');
select is(pg_temp.op(3,'note.create',pg_temp.note(3),null,'{"kind":"text","title":"Active","body":""}')->>'status','accepted','create active');
select is(pg_temp.op(4,'note.trash',pg_temp.note(1),1,'{}')->>'status','accepted','trash expired');
select is(pg_temp.op(5,'note.trash',pg_temp.note(2),1,'{}')->>'status','accepted','trash recent');
reset role;
select set_config('request.jwt.claims',
    '{"sub":"71000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
select is(dayora_api.establish_account()->>'status','accepted','second account opens');
select is(pg_temp.op(6,'note.create',pg_temp.note(4),null,'{"kind":"text","title":"Other","body":""}')->>'status','accepted','create for another account');
select is(pg_temp.op(7,'note.trash',pg_temp.note(4),1,'{}')->>'status','accepted','trash for another account');
reset role;

update dayora_domain.notes set trashed_at=now()-interval '721 hours',
    purge_after=now()-interval '1 hour' where note_id in (pg_temp.note(1),pg_temp.note(4));
update dayora_domain.notes set trashed_at=now()-interval '719 hours',
    purge_after=now()+interval '1 hour' where note_id=pg_temp.note(2);

select is((select count(*)::int from cron.job where jobname='dayora-purge-trash'
    and active and command='select dayora_internal.purge_due_trash()'),1,'the purge is scheduled once');
select ok(not has_function_privilege('authenticated','dayora_internal.purge_due_trash(integer)','EXECUTE')
    and not has_function_privilege('anon','dayora_internal.purge_due_trash(integer)','EXECUTE'),
    'clients cannot run the purge');
select is(dayora_internal.purge_due_trash(),2,'expired notes of every account are deleted');
select is((select array_agg(note_id order by note_id) from dayora_domain.notes
    where account_id in ('71000000-0000-4000-8000-000000000001','71000000-0000-4000-8000-000000000002')),
    array[pg_temp.note(2),pg_temp.note(3)],'younger and active notes stay');
select ok(exists(select 1 from dayora_internal.sync_changes c join dayora_internal.account_sync_heads h using(account_id)
    where h.account_id='71000000-0000-4000-8000-000000000001' and c.change_seq=h.head
      and c.affected_keys::text like '%'||pg_temp.note(1)||'%'),'devices are told about the deletion');
select is(dayora_internal.purge_due_trash(),0,'a second run has nothing to do');
select * from finish();
rollback;

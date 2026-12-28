begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

select is((select count(*)::int from cron.job where jobname='dayora-prune-deletion-status'
    and active and command='select dayora_internal.prune_due_deletion_status()'),1,'the cleaning is scheduled once');
select is((select count(*)::int from cron.job where jobname='dayora-purge-trash' and active),1,'the other job stays');
select ok(not has_function_privilege('authenticated','dayora_internal.prune_due_deletion_status()','EXECUTE')
    and not has_function_privilege('anon','dayora_internal.prune_due_deletion_status()','EXECUTE')
    and not has_function_privilege('service_role','dayora_internal.prune_due_deletion_status()','EXECUTE'),
    'clients cannot run it');
select ok(not has_schema_privilege('dayora_worker','dayora_internal','CREATE'),'the worker cannot create functions');

-- Finished and expired, finished and still readable, expired but not finished.
insert into dayora_internal.account_deletion_jobs(account_id,request_id,status,status_capability_digest,capability_expires_at,completed_at)
select ('97000000-0000-4000-8000-00000000000'||n)::uuid,gen_random_uuid(),(array['completed','completed','data_cleared'])[n],
    sha256(convert_to('test '||n,'UTF8')),now()+(array['-1 hour','1 hour','-1 hour'])[n]::interval,
    case when n<3 then now() end from generate_series(1,3) n;
select is(dayora_internal.prune_due_deletion_status(),1,'only the finished and expired one is forgotten');
select is((select array_agg(right(account_id::text,1) order by account_id) from dayora_internal.account_deletion_jobs
    where account_id::text like '97000000-%'),array['2','3'],'a readable one and an unfinished one stay');
select is(dayora_internal.prune_due_deletion_status(),0,'a second run has nothing to do');
select * from finish();
rollback;

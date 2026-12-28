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

select is((select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('dayora_domain','dayora_internal') and c.relkind='r'
      and c.relrowsecurity and c.relforcerowsecurity),15,'all fifteen tables enforce RLS');
select ok(not exists (select 1 from pg_roles where rolname in ('dayora_rpc','dayora_gate','dayora_worker')
    and (rolcanlogin or rolbypassrls or rolsuper or rolcreaterole or rolcreatedb)),'narrow NOLOGIN roles');
select ok(not exists (select 1 from pg_roles where rolname in ('anon','authenticated','service_role')
    and (pg_has_role(rolname,'dayora_rpc','MEMBER') or pg_has_role(rolname,'dayora_gate','MEMBER')
        or pg_has_role(rolname,'dayora_worker','MEMBER'))),'API roles cannot assume function roles');
select ok(not has_schema_privilege('authenticated','dayora_domain','USAGE')
    and not has_schema_privilege('service_role','dayora_internal','USAGE'),'private schemas have no API role grants');
select ok(not has_table_privilege('authenticated','dayora_domain.notes','SELECT')
    and not has_table_privilege('service_role','dayora_internal.sync_receipts','SELECT'),'no direct table privileges');
select ok(not exists (select 1 from pg_class c join pg_roles r on r.oid=c.relowner
    join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('dayora_domain','dayora_internal')
    and r.rolname in ('dayora_rpc','dayora_gate','dayora_worker')),'function roles own no tables');
select ok(not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname like 'dayora_%' and exists (
        select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where a.grantee=0
    )),'PUBLIC has no Dayora function execute');
select ok(not has_function_privilege('authenticated',
    'dayora_api.deletion_begin(uuid,uuid,text)','EXECUTE'),'ordinary role cannot invoke deletion worker');

set local role anon;
select throws_ok('select dayora_api.sync_state()','42501',null,'anonymous blocked');
reset role;
set local role authenticated;
set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is(dayora_api.establish_account()->>'status','auth_required','unverified C cannot establish');
select is(dayora_api.get_entity('profile')->>'status','auth_required','unverified C cannot read');

set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','B initializes');
select is(pg_temp.op(1,'note.create','30000000-0000-4000-8000-000000000002',null,null,
    '{"kind":"checklist","title":"B"}')->>'version','1','B owns a note');
select is(pg_temp.op(2,'label.create','50000000-0000-4000-8000-000000000002',null,null,
    '{"name":"Straße"}')->>'status','accepted','B creates label');
select is(dayora_api.get_entity('note','30000000-0000-4000-8000-000000000002')->'value'->>'title',
    'B','B can read own note');
select is(pg_temp.op(3,'note.update','30000000-0000-4000-8000-000000000002',null,1,
    '{"title":"still B"}')->>'version','2','B can update own note');

set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','A initializes');
select is(dayora_api.establish_account()->>'head','1','A setup retry is idempotent');
select is(dayora_api.get_entity('profile')->'value'->>'version','1','profile initialization version');
select is(dayora_api.get_entity('preferences')->'value'->>'appearance','follow_system','appearance default');
select is(dayora_api.get_entity('note','30000000-0000-4000-8000-000000000002')->>'status',
    'unavailable','A cannot read B note');
select is(pg_temp.op(3,'note.update','30000000-0000-4000-8000-000000000002',null,2,
    '{"title":"outside"}')->>'status','rejected','A cannot update B or reuse B receipt');
select is(pg_temp.op(4,'note.purge','30000000-0000-4000-8000-000000000002',null,2,'{}')->>'status',
    'rejected','A cannot delete B note');
select is(pg_temp.op(5,'note.create','30000000-0000-4000-8000-000000000005',null,null,
    '{"account_id":"10000000-0000-4000-8000-000000000002"}')->>'status','rejected','A cannot supply an owner');
select is(pg_temp.op(6,'item.create','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000002',null,'{"position":"1"}')->>'status','rejected',
    'A cannot attach item to B note');
select is(dayora_api.pull('10000000-0000-4000-8000-000000000002',1,0)->>'status',
    'rejected','A cannot reuse B cursor');
select is(dayora_api.snapshot_page('10000000-0000-4000-8000-000000000002',1,0,'note')->>'status',
    'rejected','A cannot read B snapshot');
select throws_ok('select * from dayora_domain.notes','42501',null,'A cannot select tables directly');
select throws_ok('update dayora_domain.notes set title=''outside''','42501',null,'A cannot change tables directly');
select throws_ok('select dayora_api.deletion_status(null,null,null)','42501',null,'A cannot access worker status');

select is(pg_temp.op(10,'note.create','30000000-0000-4000-8000-000000000001',null,null,
    jsonb_build_object('kind','checklist','title',repeat('😀',500)))->>'change_seq','2',
    '500 Unicode scalar values accepted including supplementary code points');
select is(pg_temp.op(11,'note.update','30000000-0000-4000-8000-000000000001',null,1,
    jsonb_build_object('title',repeat('😀',501)))->>'status','rejected','501 Unicode scalars rejected');
select is(pg_temp.op(12,'note.create','30000000-0000-4000-8000-000000000005',null,null,
    '{"kind":"other"}')->>'status','rejected','invalid note type');
select is(pg_temp.op(13,'note.create','30000000-0000-4000-8000-000000000005',null,null,
    '{"color_id":"other"}')->>'status','rejected','invalid note color');
select is(pg_temp.op(14,'note.create','30000000-0000-4000-8000-000000000005',null,null,
    jsonb_build_object('body',repeat('🗒',100000)))->>'status','accepted','100000 scalar body fits envelope');
select is(pg_temp.op(15,'note.update','30000000-0000-4000-8000-000000000005',null,1,
    jsonb_build_object('body',repeat('a',100001)))->>'status','rejected','body bound is enforced');
select is(pg_temp.op(16,'item.create','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000005',null,'{"position":"1"}')->>'status','rejected','text note cannot parent item');
select is(pg_temp.op(17,'item.create','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001',null,'{"content":"first","position":"10"}')->>'status',
    'accepted','checklist item accepts own parent');
select is(pg_temp.op(18,'item.update','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001',1,'{"completed":true,"position":"8"}')->>'version','2',
    'checklist completion and ordering increment item version');
select is(dayora_api.get_entity('item','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001')->'value'->>'position','8','decimal string rank');
select is(pg_temp.op(40,'item.reorder','30000000-0000-4000-8000-000000000001',null,null,
    '{"items":[{"id":"40000000-0000-4000-8000-000000000001","expected":"2","position":"1"}]}')->>'status',
    'accepted','atomic checklist reorder accepts current item versions');
select is(pg_temp.op(41,'item.reorder','30000000-0000-4000-8000-000000000001',null,null,
    '{"items":[{"id":"40000000-0000-4000-8000-000000000001","expected":"2","position":"4"}]}')->>'status',
    'conflict','atomic reorder rejects stale item version');
select is(dayora_api.note_children('30000000-0000-4000-8000-000000000001','item')->'records'->0->>'position',
    '1','own note child list returns updated rank');
select is(dayora_api.note_children('30000000-0000-4000-8000-000000000002','item')->>'status',
    'unavailable','foreign child list is unavailable');
select is(pg_temp.op(19,'membership.link','50000000-0000-4000-8000-000000000002',
    '30000000-0000-4000-8000-000000000001',null,'{}')->>'status','rejected',
    'A cannot link B label');
select is(pg_temp.op(20,'label.create','50000000-0000-4000-8000-000000000001',null,null,
    '{"name":"  STRASSE "}')->>'status','accepted','A can create normalized name same as B');
select is(pg_temp.op(21,'label.create','50000000-0000-4000-8000-000000000003',null,null,
    '{"name":"Straße"}')->>'status','rejected','full Unicode fold prevents duplicate label');
select is(pg_temp.op(22,'label.create','50000000-0000-4000-8000-000000000003',null,null,
    jsonb_build_object('name',U&'Cafe\0301'))->>'status','accepted','decomposed Unicode label accepted');
select is(pg_temp.op(23,'label.create','50000000-0000-4000-8000-000000000004',null,null,
    '{"name":"CAFÉ"}')->>'status','rejected','NFC plus fold makes equivalent names collide');
select is(pg_temp.op(24,'membership.link','50000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001',null,'{}')->>'version','1','own note-label pair accepts link');
select is(pg_temp.op(25,'membership.link','50000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000005',null,'{}')->>'version','1','same label links another own note');
select is(pg_temp.op(26,'label.remove','50000000-0000-4000-8000-000000000001',null,1,'{}')->>'status',
    'accepted','removing label unlinks both notes');
select is(jsonb_array_length(dayora_api.pull('10000000-0000-4000-8000-000000000001',1,
    ((dayora_api.sync_state()->>'head')::bigint)-1,null,1)->'groups'->0->'records'),2,
    'one complete label group contains the retirement and relationship marker');

select is(pg_temp.op(27,'note.pin','30000000-0000-4000-8000-000000000001',null,1,
    '{"pinned":true}')->>'version','2','pin increments note version');
select is(pg_temp.op(27,'note.pin','30000000-0000-4000-8000-000000000001',null,1,
    '{"pinned":true}')->>'version','2','lost acknowledgement replay keeps original version');
select is(pg_temp.op(27,'note.pin','30000000-0000-4000-8000-000000000001',null,1,
    '{"pinned":false}')->>'reason','operation_mismatch','changed replay payload rejected');
select is(pg_temp.op(28,'note.update','30000000-0000-4000-8000-000000000001',null,1,
    '{"title":"stale"}')->>'status','conflict','stale expected version returns conflict');
select is(pg_temp.op(29,'note.archive','30000000-0000-4000-8000-000000000001',null,2,
    '{"archived":true}')->>'version','3','archive version');
select is(pg_temp.op(30,'note.trash','30000000-0000-4000-8000-000000000001',null,3,'{}')->>'version',
    '4','trash version');
select is((v->>'purge_after')::timestamptz-(v->>'trashed_at')::timestamptz,interval '720 hours',
    'trash deadline is 30 days after acceptance')
from (select dayora_api.get_entity('note','30000000-0000-4000-8000-000000000001')->'value' as v) x;
select is(pg_temp.op(31,'note.restore','30000000-0000-4000-8000-000000000001',null,4,'{}')->>'version',
    '5','restore before expiry');
select ok((v->>'pinned')::boolean and (v->>'archived_at') is not null and (v->>'trashed_at') is null,
    'restore preserves archive and pin')
from (select dayora_api.get_entity('note','30000000-0000-4000-8000-000000000001')->'value' as v) x;
select is(pg_temp.op(32,'note.purge','30000000-0000-4000-8000-000000000001',null,5,'{}')->>'reason',
    'invalid_state','manual purge requires Trash');

select is(dayora_api.pull('10000000-0000-4000-8000-000000000001',1,0,null,1)->>'after','1',
    'first page returns first complete group');
select is(dayora_api.pull('10000000-0000-4000-8000-000000000001',1,1,2,1)->>'after','2',
    'interrupted pull can continue up to fixed watermark');
select ok((dayora_api.snapshot_page('10000000-0000-4000-8000-000000000001',1,0,'note',null,null,1)
    ->>'more')::boolean,'snapshot uses bounded continuation');

select is(pg_temp.op(33,'note.trash','30000000-0000-4000-8000-000000000001',null,5,'{}')->>'version',
    '6','trash before permanent purge');
select is(pg_temp.op(34,'note.purge','30000000-0000-4000-8000-000000000001',null,6,'{}')->>'version',
    '7','manual purge retires note version');
select is(pg_temp.op(35,'note.create','30000000-0000-4000-8000-000000000001',null,null,'{}')->>'status',
    'terminal','retired UUID cannot be recreated within current epoch');
select is(dayora_api.get_entity('note','30000000-0000-4000-8000-000000000001')->'value'->>'retired','true',
    'retirement projection omits live content');
select is(dayora_api.get_entity('item','40000000-0000-4000-8000-000000000001',
    '30000000-0000-4000-8000-000000000001')->>'status','unavailable','dependent item removed');

select is(pg_temp.op(36,'note.trash','30000000-0000-4000-8000-000000000005',null,1,'{}')->>'status',
    'accepted','second note prepared for timed cleanup');
select is(pg_temp.op(42,'note.create','30000000-0000-4000-8000-000000000006',null,null,'{}')->>'status',
    'accepted','third note prepared for timed cleanup');
select is(pg_temp.op(43,'note.trash','30000000-0000-4000-8000-000000000006',null,1,'{}')->>'status',
    'accepted','third note moved to Trash');

reset role;
select throws_ok($sql$ update dayora_domain.labels set account_id='10000000-0000-4000-8000-000000000002'
    where label_id='50000000-0000-4000-8000-000000000003' $sql$,'23514',null,'owner invariant defends database writes');
select throws_ok($sql$ insert into dayora_domain.note_labels(account_id,note_id,label_id)
    values ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000005',
    '50000000-0000-4000-8000-000000000002') $sql$,'23503',null,'composite foreign key blocks foreign label');
select throws_ok($sql$ delete from auth.users where id='10000000-0000-4000-8000-000000000002' $sql$,
    '23503',null,'Auth deletion cannot bypass domain cleanup');

update dayora_domain.notes set trashed_at=now()-interval '721 hours',purge_after=now()-interval '1 hour'
where account_id='10000000-0000-4000-8000-000000000001'
  and note_id in ('30000000-0000-4000-8000-000000000005','30000000-0000-4000-8000-000000000006');
update dayora_internal.sync_changes set recorded_at=now()-interval '91 days'
where account_id='10000000-0000-4000-8000-000000000001';
update dayora_internal.sync_receipts set created_at=now()-interval '91 days'
where account_id='10000000-0000-4000-8000-000000000001';

set local role authenticated;
select is(pg_temp.op(37,'note.restore','30000000-0000-4000-8000-000000000005',null,2,'{}')->>'reason',
    'invalid_state','expired note cannot be restored');
reset role;
set local role service_role;
select is(dayora_api.purge_expired_trash('10000000-0000-4000-8000-000000000001',2),2,
    'server-only cleanup purges both expired notes');
reset role;
select is((select jsonb_array_length(c.affected_keys) from dayora_internal.sync_changes c
    join dayora_internal.account_sync_heads h using(account_id)
    where h.account_id='10000000-0000-4000-8000-000000000001' and c.change_seq=h.head),
    2,'maintenance publishes one complete group for both purges');
set local role service_role;
select is(dayora_api.compact_sync('10000000-0000-4000-8000-000000000001')->>'epoch','2',
    'compaction advances epoch under account lock');
reset role;
set local role authenticated;
select is(dayora_api.pull('10000000-0000-4000-8000-000000000001',1,0)->>'status',
    'snapshot_required','old epoch requires recovery');
select is(dayora_api.pull('10000000-0000-4000-8000-000000000001',2,0)->>'status',
    'snapshot_required','expired cursor requires recovery even with current epoch');
select is(pg_temp.op(27,'note.pin','30000000-0000-4000-8000-000000000001',null,1,
    '{"pinned":true}')->>'status','stale_epoch','compacted receipt cannot rerun an old envelope');
select is(pg_temp.op(38,'note.create','30000000-0000-4000-8000-000000000005',null,null,'{}',2)->>'status',
    'terminal','retired ID persists after compaction');

set local request.jwt.claims='{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated"}';
select is(dayora_api.establish_account()->>'status','accepted','deletion fixture established');
reset role;
set local role service_role;
select is(dayora_api.deletion_begin('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004',repeat('x',43))->>'status','fenced','server fences account first');
select is(dayora_api.deletion_begin('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004',repeat('x',43))->>'revision','1','same deletion request is idempotent');
select is(dayora_api.deletion_status('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004',repeat('y',43))->>'status','unavailable','wrong capability denied');
reset role;
set local role authenticated;
select is(dayora_api.establish_account()->>'status','auth_required','old context cannot re-establish fenced account');
select is(dayora_api.get_entity('profile')->>'status','auth_required','old context cannot read fenced account');
select is(dayora_api.pull('10000000-0000-4000-8000-000000000004',1,0)->>'status','auth_required',
    'old context cannot pull after fence');
select is(pg_temp.op(39,'profile.update',null,null,1,'{"display_name":"blocked"}')->>'status',
    'auth_required','old context cannot mutate after fence');
reset role;
set local role service_role;
select is(dayora_api.deletion_retry('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004')->>'status','fenced','failed cleanup remains fenced');
select is(dayora_api.deletion_clear('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004')->>'status','data_cleared','worker clears owned data');
select is(dayora_api.deletion_clear('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004')->>'revision','3','cleanup retry remains idempotent');
select is(dayora_api.deletion_finish('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004')->>'status','data_cleared','cannot complete before Auth removal');
reset role;
delete from auth.users where id='10000000-0000-4000-8000-000000000004';
set local role service_role;
select is(dayora_api.deletion_finish('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004')->>'status','completed','completion after synthetic Auth removal');
select is(dayora_api.deletion_status('10000000-0000-4000-8000-000000000004',
    '60000000-0000-4000-8000-000000000004',repeat('x',43))->>'status','completed',
    'valid capability can recover result after Auth removal');
reset role;
set local role authenticated;
select is(dayora_api.establish_account()->>'status','auth_required','deleted account cannot be re-established');
reset role;

select * from finish();
rollback;

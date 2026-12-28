begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

insert into auth.users(id,email,email_confirmed_at) values
    ('71000000-0000-4000-8000-000000000001','large-label@example.invalid',now()),
    ('71000000-0000-4000-8000-000000000002','note-children@example.invalid',now()),
    ('71000000-0000-4000-8000-000000000003','large-pull@example.invalid',now());

create function pg_temp.op(n integer,p_command text,p_id uuid,p_parent uuid,p_expected bigint,p_body jsonb)
returns jsonb language sql set search_path = '' as $$
    select dayora_api.mutate(('72000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
        1,p_command,p_id,p_parent,p_expected,p_body)
$$;
create function pg_temp.label_note(n integer)
returns uuid language sql immutable as $$
    select ('73000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid
$$;

set local role authenticated;
set local request.jwt.claims='{"sub":"71000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is(dayora_api.establish_account()->>'head','1','large-label account is admitted');
select is(pg_temp.op(1,'label.create','74000000-0000-4000-8000-000000000001',null,null,
    '{"name":"Large label"}')->>'change_seq','2','label is created at the expected head');

reset role;
-- Privileged fixture setup only: pre-existing links avoid thousands of setup RPCs.
insert into dayora_domain.notes(account_id,note_id)
select '71000000-0000-4000-8000-000000000001',pg_temp.label_note(n) from generate_series(1,2500) n;
insert into dayora_domain.note_labels(account_id,note_id,label_id)
select '71000000-0000-4000-8000-000000000001',pg_temp.label_note(n),
    '74000000-0000-4000-8000-000000000001' from generate_series(1,2500) n;
select ok(octet_length((jsonb_build_array(jsonb_build_object(
    'kind','label','id','74000000-0000-4000-8000-000000000001')) ||
    jsonb_agg(jsonb_build_object('kind','membership','id',label_id,'parent',note_id)))::text)>262144,
    'fixture exceeds the deployed affected-key metadata limit')
from dayora_domain.note_labels where account_id='71000000-0000-4000-8000-000000000001';

-- A deterministic receipt written by the previously deployed implementation.
insert into dayora_internal.sync_receipts(account_id,op_id,epoch,request_fingerprint,result)
values ('71000000-0000-4000-8000-000000000001','72000000-0000-4000-8000-000000000002',1,
    sha256(convert_to(jsonb_build_array(1::bigint,'label.remove',
        '74000000-0000-4000-8000-000000000001'::uuid,null::uuid,1::bigint,'{}'::jsonb)::text,'UTF8')),
    '{"status":"rejected","reason":"constraint"}');

set local role authenticated;
select is(pg_temp.op(2,'label.remove','74000000-0000-4000-8000-000000000001',null,1,'{}'),
    '{"status":"rejected","reason":"constraint"}'::jsonb,'legacy rejected receipt is unchanged');
select is(pg_temp.op(2,'label.remove','74000000-0000-4000-8000-000000000001',null,2,'{}')->>'reason',
    'operation_mismatch','changing the legacy envelope is rejected');
select is(dayora_api.sync_state()->>'head','2','legacy rejected replay does not advance the head');
select is(pg_temp.op(3,'label.remove','74000000-0000-4000-8000-000000000001',null,1,'{}'),
    '{"status":"accepted","version":"2","change_seq":"3"}'::jsonb,'2,500 memberships retire in one accepted group');
select is(pg_temp.op(3,'label.remove','74000000-0000-4000-8000-000000000001',null,1,'{}'),
    '{"status":"accepted","version":"2","change_seq":"3"}'::jsonb,'accepted replay keeps the recorded version and sequence');
select is(dayora_api.sync_state()->>'head','3','replay does not advance the account head');
select is(jsonb_array_length(dayora_api.pull('71000000-0000-4000-8000-000000000001',1,2,3,1)
    ->'groups'->0->'records'),2,'one group contains only the retirement and fixed-size relationship marker');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000001',1,2,3,1)
    ->'groups'->0->'records'->1->'key'->>'kind','label_memberships_retired',
    'pull projects the explicit relationship marker');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000001',1,2,3,1)
    ->'groups'->0->'records'->1->'value',
    '{"retired":true,"version":"2","scope":"label_memberships"}'::jsonb,
    'relationship marker carries the final retirement version');
select is(dayora_api.get_entity('label','74000000-0000-4000-8000-000000000001')->'value'->>'retired',
    'true','current label read returns a retirement marker');
select is(jsonb_array_length(dayora_api.snapshot_page('71000000-0000-4000-8000-000000000001',1,3,'membership')
    ->'records'),0,'fresh snapshot omits all pairs of the retired label');
select is(pg_temp.op(4,'membership.link','74000000-0000-4000-8000-000000000001',
    pg_temp.label_note(1),2,'{}')->>'status','rejected','a previously linked pair cannot be relinked');
select is(pg_temp.op(5,'label.create','74000000-0000-4000-8000-000000000001',null,null,'{"name":"Reuse"}')
    ->>'status','terminal','retired label identity cannot be recreated');
reset role;
select is((select count(*)::integer from dayora_domain.note_labels
    where account_id='71000000-0000-4000-8000-000000000001' and not linked and version=2),
    2500,'every membership was atomically unlinked and advanced exactly once');

set local role authenticated;
set local request.jwt.claims='{"sub":"71000000-0000-4000-8000-000000000002","role":"authenticated"}';
select is(dayora_api.establish_account()->>'status','accepted','note-children account is admitted');
select is(pg_temp.op(10,'note.create','75000000-0000-4000-8000-000000000001',null,null,
    '{"kind":"checklist"}')->>'version','1','checklist header starts at version one');
select is(pg_temp.op(11,'item.create','76000000-0000-4000-8000-000000000001',
    '75000000-0000-4000-8000-000000000001',null,'{"position":"10"}')->>'version','1','first item created');
select is(pg_temp.op(12,'item.create','76000000-0000-4000-8000-000000000002',
    '75000000-0000-4000-8000-000000000001',null,'{"position":"20"}')->>'version','1','second item created');

select is(dayora_api.note_children('75000000-0000-4000-8000-000000000001','item',null,null,null,1)
    ->>'head','4','first page pins the head');
select is(dayora_api.note_children('75000000-0000-4000-8000-000000000001','item',4,
    '76000000-0000-4000-8000-000000000001',10,1)->'records'->0->>'item_id',
    '76000000-0000-4000-8000-000000000002','continuation works at the same head');
select is(pg_temp.op(13,'item.update','76000000-0000-4000-8000-000000000002',
    '75000000-0000-4000-8000-000000000001',1,'{"position":"5"}')->>'version','2',
    'independent item edit changes the keyset before the old anchor');
select is(dayora_api.note_children('75000000-0000-4000-8000-000000000001','item',4,
    '76000000-0000-4000-8000-000000000001',10,1),'{"status":"restart_required"}'::jsonb,
    'stale child-page continuation returns restart without records');
select is(dayora_api.note_children('75000000-0000-4000-8000-000000000001','item',null,null,null,1)
    ->'records'->0->>'item_id','76000000-0000-4000-8000-000000000002','restarting observes the new first child');
select is(dayora_api.get_entity('note','75000000-0000-4000-8000-000000000001')->'value'->>'version',
    '1','independent child mutation leaves the note header version unchanged');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000002',1,4,5)->'groups'->0->'records'->1
    ->'value'->>'note_id','75000000-0000-4000-8000-000000000001','live child group includes the parent projection');
select is(pg_temp.op(14,'label.create','74000000-0000-4000-8000-000000000002',null,null,
    '{"name":"Checklist label"}')->>'change_seq','6','second account creates its own label');
select is(pg_temp.op(15,'membership.link','74000000-0000-4000-8000-000000000002',
    '75000000-0000-4000-8000-000000000001',null,'{}')->>'change_seq','7','membership change has its own sequence');
with page as (
    select dayora_api.pull('71000000-0000-4000-8000-000000000002',1,6,7) value
)
select is((select array_agg(record->'key'->>'kind' order by record->'key'->>'kind')
    from jsonb_array_elements(page.value->'groups'->0->'records') record),
    array['label','membership','note']::text[],'live membership group includes both dependencies')
from page;

set local request.jwt.claims='{"sub":"71000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is(dayora_api.establish_account()->>'status','accepted','oversized-pull account is admitted');
select is(dayora_api.note_children('75000000-0000-4000-8000-000000000001','item')->>'status',
    'unavailable','another account cannot retrieve the child pages');

reset role;
-- One synthetic multi-note commit group. Existing public RPCs do not create this group shape.
insert into dayora_domain.notes(account_id,note_id,body)
select '71000000-0000-4000-8000-000000000003',
    ('77000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,repeat('📓',100000)
from generate_series(1,6) n;
select is((select dayora_internal.emit('71000000-0000-4000-8000-000000000003',
    jsonb_agg(jsonb_build_object('kind','note','id',note_id) order by note_id),clock_timestamp())
    from dayora_domain.notes where account_id='71000000-0000-4000-8000-000000000003'),
    2::bigint,'six current note bodies share a synthetic oversized projection group');

set local role authenticated;
select is(dayora_api.pull('71000000-0000-4000-8000-000000000003',1,0)->>'after',
    '1','pull returns only the preceding complete group without advancing into the oversized group');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000003',1,1,2),
    '{"status":"snapshot_required","epoch":"1","floor":"0","reason":"large_group"}'::jsonb,
    'oversized first group explicitly requires a snapshot without partial records or a new cursor');
select is(dayora_api.sync_state()->>'head','2','fresh snapshot start includes the oversized group');
select is(jsonb_array_length(dayora_api.snapshot_page('71000000-0000-4000-8000-000000000003',1,2,'note',null,null,100)
    ->'records'),5,'snapshot byte budget permits a bounded first page of five large notes');
select ok((dayora_api.snapshot_page('71000000-0000-4000-8000-000000000003',1,2,'note',null,null,100)
    ->>'more')::boolean,'snapshot has a continuation before the final note');
select is(pg_temp.op(20,'note.create','76900000-0000-4000-8000-000000000001',null,null,'{}')
    ->>'change_seq','3','a note inserted behind the snapshot keyset is recorded after the start fence');
select is(jsonb_array_length(dayora_api.snapshot_page('71000000-0000-4000-8000-000000000003',1,2,'note',
    '77000000-0000-4000-8000-000000000005',null,100)->'records'),1,'keyset continuation returns the final baseline note');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000003',1,2,3)->'groups'->0->'records'->0
    ->'key'->>'id','76900000-0000-4000-8000-000000000001','post-fence replay recovers the behind-anchor insert');
select is(dayora_api.pull('71000000-0000-4000-8000-000000000003',1,2,3)->>'after',
    '3','replay reaches the final watermark without serving the oversized group again');

reset role;
select * from finish();
rollback;

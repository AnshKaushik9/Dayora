-- Device details, the end of all sessions after a password change, and the
-- record behind the emails about new devices.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

-- A: password. B: another account. C: never opened Dayora.
insert into auth.users(id,email,email_confirmed_at,encrypted_password)
select ('a1000000-0000-4000-8000-00000000000'||n)::uuid,'security-'||n||'@example.invalid',now()-interval '1 day','old'
from generate_series(1,3) n;
create function pg_temp.uid(n integer) returns uuid language sql as $$
    select ('a1000000-0000-4000-8000-00000000000'||n)::uuid
$$;
create function pg_temp.sid(n integer) returns uuid language sql as $$
    select ('a2000000-0000-4000-8000-0000000000'||lpad(n::text,2,'0'))::uuid
$$;
-- A sign-in as Supabase Auth stores it: first the session, then its method.
create function pg_temp.sign_in(account integer,session integer,method text)
returns void language sql as $$
    insert into auth.sessions(id,user_id,created_at,updated_at) values(pg_temp.sid(session),pg_temp.uid(account),now(),now());
    insert into auth.mfa_amr_claims(id,session_id,authentication_method,created_at,updated_at)
        values(gen_random_uuid(),pg_temp.sid(session),method,now(),now());
$$;
create function pg_temp.act(account integer,session integer) returns void language sql as $$
    select set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.uid(account),'role','authenticated',
        'session_id',pg_temp.sid(session),'amr',jsonb_build_array(jsonb_build_object('method','password',
            'timestamp',extract(epoch from now())::bigint)))::text,true)
$$;
create function pg_temp.register(device integer,proof text,label text default null,country text default null)
returns text language plpgsql as $$
begin
    perform set_config('request.headers',jsonb_build_object('cf-ipcountry',country)::text,true);
    return dayora_api.register_session(('a3000000-0000-4000-8000-00000000000'||device)::uuid,
        'Maker Model '||device,'phone','Android 11','0.1.0',label,proof)->>'status';
end;
$$;
create function pg_temp.notices(session integer) returns text language sql security definer as $$
    select coalesce(string_agg(announced::text||' '||coalesce(label,name,'-'),','),'none')
    from dayora_internal.sign_in_notices where session_id=pg_temp.sid(session)
$$;

select pg_temp.sign_in(1,1,'password');
select pg_temp.sign_in(2,2,'password');
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.notices(1),'none','the first sign-in of an account needs no email');
set local role authenticated;
select pg_temp.act(2,2);
select is(dayora_api.establish_account()->>'status','accepted','B opens');
select pg_temp.act(1,1);
select is(dayora_api.establish_account()->>'status','accepted','A opens');
select is(pg_temp.register(1,repeat('p',43),'Phone of A','de'),'accepted','A registers its first device');
select is(dayora_api.list_sessions()->'sessions'->0->>'label','Phone of A','the list has the name given by its owner');
select is(dayora_api.list_sessions()->'sessions'->0->>'name','Maker Model 1','and maker and model');
select is(dayora_api.list_sessions()->'sessions'->0->>'country','DE','and the country of the sign-in');
select is(pg_temp.register(1,repeat('p',43),'Phone of A','FR'),'accepted','it registers again elsewhere');
select is(dayora_api.list_sessions()->'sessions'->0->>'country','DE','the country of the sign-in stays');
select is(dayora_api.register_session('a3000000-0000-4000-8000-000000000001','Phone','phone','Android 11','0.1')->>'status',
    'accepted','an older version of the app still registers');
select pg_temp.act(2,2);
select is(pg_temp.register(2,null,null,'XX'),'accepted','B registers from an unknown place');
select ok(not (dayora_api.list_sessions()->'sessions'->0 ? 'country'),'which is left out');

-- Sign-ins of A: known device, new device, a made-up claim, recovery code, Google.
reset role;
select pg_temp.sign_in(1,3,'password');
select pg_temp.sign_in(1,4,'password');
select pg_temp.sign_in(1,5,'password');
select pg_temp.sign_in(1,6,'otp');
select pg_temp.sign_in(1,7,'oauth');
select pg_temp.sign_in(3,8,'password');
set constraints all immediate;
set constraints all deferred;
select is(pg_temp.notices(3),'false -','a sign-in is recorded without the app');
select is(pg_temp.notices(6),'none','a recovery code is none');
select is(pg_temp.notices(7),'false -','Google counts too');
select is(pg_temp.notices(8),'none','an account that never opened Dayora is none');
set local role authenticated;
select pg_temp.act(1,3);
select pg_temp.register(1,repeat('p',43),'Phone of A');
select is(pg_temp.notices(3),'none','a known device needs no email');
select pg_temp.act(1,4);
select pg_temp.register(2,repeat('q',43),'New phone','IN');
select is(pg_temp.notices(4),'true New phone','a new device does');
select pg_temp.register(2,repeat('q',43),'New phone','IN');
select is(pg_temp.notices(4),'true New phone','registering again does not make it known');
select pg_temp.act(1,5);
select pg_temp.register(1,null,'Phone of A');
select is(pg_temp.notices(5),'true Phone of A','the visible number of a known device proves nothing');
select pg_temp.act(2,2);
select pg_temp.register(2,repeat('p',43));
select is((dayora_api.list_sessions()->'sessions'->0->>'current')::boolean,true,'B can use the same secret for itself');

reset role;
select is((select count(*)::integer from dayora_internal.account_devices where proof=sha256(convert_to(repeat('p',43),'UTF8'))),
    0,'no secret is stored as it is');
select is((select count(distinct proof)::integer from dayora_internal.account_devices),3,'accounts cannot be linked through it');

-- Sending. The Google sign-in has not named its device and waits.
set local role service_role;
create temporary table first_claim as select dayora_api.sign_in_notices_claim() as items;
select is((select jsonb_array_length(items) from first_claim),2,'the two announced ones are due');
select is((select items->0->>'email' from first_claim),'security-1@example.invalid','with the address of the account');
select is(jsonb_array_length(dayora_api.sign_in_notices_claim()),0,'a second run gets none of them');
select is(dayora_api.sign_in_notice_sent(pg_temp.sid(4))->>'status','accepted','one was sent');
select is(dayora_api.sign_in_notice_sent(pg_temp.sid(4))->>'status','unknown','and only once');
reset role;
update dayora_internal.sign_in_notices set claimed_at=now()-interval '6 minutes' where claimed_at is not null;
update dayora_internal.sign_in_notices set signed_in_at=now()-interval '3 minutes' where session_id=pg_temp.sid(7);
select set_eq('select dayora_internal.due_sign_in_notices()',array[pg_temp.sid(5),pg_temp.sid(7)],
    'a failed one is tried again, a silent one is due after two minutes, a sent one never');
update dayora_internal.sign_in_notices set attempts=5 where session_id=pg_temp.sid(5);
update dayora_internal.sign_in_notices set signed_in_at=now()-interval '25 hours' where session_id=pg_temp.sid(7);
select is_empty('select dayora_internal.due_sign_in_notices()','five attempts or one day end it');
update dayora_internal.sign_in_notices set signed_in_at=now()-interval '3 minutes' where session_id=pg_temp.sid(7);
insert into dayora_internal.sign_in_notices(session_id,account_id,sent_at)
    select gen_random_uuid(),pg_temp.uid(1),now() from generate_series(1,9);
select is_empty('select dayora_internal.due_sign_in_notices()','ten emails a day are enough for one account');
set local role authenticated;
select pg_temp.act(1,4);
select pg_temp.register(2,repeat('q',43),'New phone');
reset role;
select is((select sent_at is not null from dayora_internal.sign_in_notices where session_id=pg_temp.sid(4)),true,
    'registering later changes nothing about a sent one');

-- A failing record must not stop a sign-in.
alter table dayora_internal.sign_in_notices add constraint broken check (session_id<>pg_temp.sid(9)) not valid;
select pg_temp.sign_in(1,9,'password');
select lives_ok('set constraints all immediate','a sign-in works without its record');
set constraints all deferred;
select is((select count(*)::integer from auth.sessions where id=pg_temp.sid(9)),1,'and is stored');

-- Changing the password.
update auth.users set updated_at=now() where id=pg_temp.uid(1);
set local role authenticated;
select pg_temp.act(1,1);
select is(dayora_api.sync_state()->>'status','accepted','other changes of the user end nothing');
reset role;
update auth.users set encrypted_password='new' where id=pg_temp.uid(1);
set local role authenticated;
select pg_temp.act(1,1);
select is(dayora_api.sync_state()->>'status','auth_required','the device that changed it is refused');
select is(dayora_api.session_state(),'{"status":"revoked","reason":"password"}'::jsonb,'and is told why');
select is(dayora_api.establish_account()->>'status','auth_required','no admission');
select is(pg_temp.register(1,repeat('p',43)),'auth_required','no registration');
select is(dayora_api.mutate(gen_random_uuid(),1,'note.create',gen_random_uuid(),null,null,'{"title":"x"}')->>'status',
    'auth_required','no writes');
select pg_temp.act(1,4);
select is(dayora_api.pull(pg_temp.uid(1),1,0)->>'status','auth_required','so is every other device');
select pg_temp.act(1,9);
select is(dayora_api.session_state()->>'reason','password','also one that never registered');
select pg_temp.act(2,2);
select is(dayora_api.sync_state()->>'status','accepted','another account goes on');
select ok(not (dayora_api.session_state() ? 'reason'),'without a reason');
reset role;
select pg_temp.sign_in(1,10,'password');
set constraints all immediate;
set constraints all deferred;
set local role authenticated;
select pg_temp.act(1,10);
select is(dayora_api.sync_state()->>'status','accepted','a new sign-in opens the account');
select is(jsonb_array_length(dayora_api.list_sessions()->'sessions'),1,'and is its only session');
select pg_temp.register(1,repeat('p',43));
select is(pg_temp.notices(10),'none','on a device that is still known');
reset role;
select lives_ok($$update auth.users set encrypted_password='x' where id=pg_temp.uid(3)$$,
    'an account without data changes its password as well');

-- Who may do what.
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace, unnest(array['anon','authenticated']) r
    where n.nspname in ('dayora_api','dayora_internal') and p.proname in ('sign_in_notices_claim','sign_in_notice_sent',
        'notice_recipient','due_sign_in_notices','deliver_sign_in_notices','password_changed','signed_in','request_country','platform_session_reason')
      and has_function_privilege(r,p.oid,'execute')),0,'no client can send, claim or read notices');
select is((select count(*)::integer from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='dayora_api' and p.proname='register_session'),1,'one register_session, so calls stay unambiguous');
select is((select count(*)::integer from cron.job where jobname='dayora-sign-in-notices' and active),1,'the job exists once');
select is((select count(*)::integer from net.http_request_queue),0,'nothing is sent without address and key');
select lives_ok('select dayora_internal.deliver_sign_in_notices()','and the job is harmless then');
insert into dayora_internal.sign_in_notices(session_id,account_id) values(gen_random_uuid(),pg_temp.uid(3));
delete from auth.users where id=pg_temp.uid(3);
select is((select count(*)::integer from dayora_internal.sign_in_notices where account_id=pg_temp.uid(3)),0,'a deleted account leaves no notice');
select * from finish();
rollback;

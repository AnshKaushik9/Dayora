-- Asks once per query, not once per row, whether the account is admitted.
--
-- The rule stays the same: a row is visible only to its own admitted account.
-- Because account_id must equal the caller, admitted(account_id) and
-- admitted(actor()) have the same answer, and it cannot change within a query.
do $$
declare
    target record;
    changed integer := 0;
    rule constant text := 'account_id = (select dayora_internal.actor()) '
        'and (select dayora_internal.admitted(dayora_internal.actor()))';
begin
    for target in
        select schemaname, tablename from pg_catalog.pg_policies
        where schemaname in ('dayora_domain', 'dayora_internal') and policyname = 'rpc_scope'
    loop
        execute pg_catalog.format('alter policy rpc_scope on %I.%I using (%s) with check (%s)',
            target.schemaname, target.tablename, rule, rule);
        changed := changed + 1;
    end loop;
    if changed <> 11 then
        raise exception 'expected 11 account policies, found %', changed;
    end if;
end;
$$;

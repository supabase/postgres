-- This test runs last.
-- It checks that no earlier smoke test left an extension behind, so every test starts from what a new hosted project has.
begin;

-- pgTAP itself is created here and rolled back with the transaction.
set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(1);

-- orioledb is left out because only the OrioleDB build has it.
select is(
  (select array_agg(extname::text order by extname)
     from pg_extension
    where extname not in ('orioledb', 'pgtap')),
  array['pg_stat_statements', 'pgcrypto', 'plpgsql', 'supabase_vault', 'uuid-ossp'],
  'only the extensions a new hosted project has are installed'
);

select * from finish();
rollback;

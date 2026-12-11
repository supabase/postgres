-- This test runs last.
-- It checks that no earlier test left anything behind.
-- Each test creates the extensions it uses and drops them at the end, so only what a new hosted project starts with should be here.
-- orioledb is left out because only the OrioleDB build has it.
select extname
  from pg_extension
 where extname <> 'orioledb'
 order by extname;

-- Some extensions leave their schema behind when dropped, so check schemas too.
select nspname
  from pg_namespace
 where nspname not like 'pg\_%'
   and nspname <> 'information_schema'
 order by nspname;

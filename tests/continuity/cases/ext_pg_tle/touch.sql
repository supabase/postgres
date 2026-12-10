-- ext_pg_tle touch: run the update ladder through the installed TLE (add a
-- 1.1 -> 1.2 path, move the default, ALTER EXTENSION UPDATE), then roll back
-- (TLE catalog changes and extension DDL are transactional) so verify.sql
-- still passes.
begin;
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_tle' \gset
set local search_path = :psch, public;

select install_update_path(
  'ts_ext_pg_tle_demo', '1.1', '1.2',
  $tle$ create or replace function answer() returns int language sql immutable as $f$ select 43 $f$; $tle$);
select set_default_version('ts_ext_pg_tle_demo', '1.2');

do $$
declare
  p text;
begin
  select path into p from extension_update_paths('ts_ext_pg_tle_demo') where source = '1.0' and target = '1.2';
  assert p = '1.0--1.1--1.2', 'multi-hop update path, got ' || coalesce(p, 'null');
  assert (select default_version from available_extensions() where name = 'ts_ext_pg_tle_demo') = '1.2', 'default moved to 1.2';
end $$;

alter extension ts_ext_pg_tle_demo update;

do $$
begin
  assert (select extversion from pg_extension where extname = 'ts_ext_pg_tle_demo') = '1.2', 'updated to 1.2';
  assert ts_ext_pg_tle.greet() = 'hello from 1.1', 'greet() from the 1.1 step, got ' || ts_ext_pg_tle.greet();
  assert ts_ext_pg_tle.answer() = 43, 'answer() from the 1.2 step, got ' || ts_ext_pg_tle.answer();
  assert ts_ext_pg_tle.added_in_11() = 'new', 'function added by the 1.1 step exists';
  insert into ts_ext_pg_tle.notes values (3, 'three');
  assert (select count(*) from ts_ext_pg_tle.notes) = 3, 'extension table is writable after the update';
end $$;
rollback;

-- ext_pg_tle exercise: install, create, update and drop a per-backend TLE.
-- Everything (including pg_tle's own catalog writes) is rolled back.
begin;
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_tle' \gset
select 'tsx_ext_pg_tle_' || pg_backend_pid() as sch \gset
select set_config('tsx.sch', :'sch', true);
create schema :"sch";
set local search_path = :psch, public;

select install_extension(:'sch', '1.0', 'exercise',
  $tle$ create function f() returns int language sql as $f$ select 1 $f$; $tle$);
select install_update_path(:'sch', '1.0', '2.0',
  $tle$ create or replace function f() returns int language sql as $f$ select 2 $f$; $tle$);
create extension :"sch" with schema :"sch";

do $$
declare
  s text := current_setting('tsx.sch');
  v int;
begin
  assert (select count(*) from available_extensions() where name = s) = 1, 'TLE is listed';
  execute format('select %I.f()', s) into v;
  assert v = 1, 'f() at 1.0, got ' || v;
  perform set_default_version(s, '2.0');
  execute format('alter extension %I update', s);
  execute format('select %I.f()', s) into v;
  assert v = 2, 'f() at 2.0, got ' || v;
  assert (select extversion from pg_extension where extname = s) = '2.0', 'extension at 2.0';

  -- cannot uninstall while created; can after drop
  begin
    perform uninstall_extension(s);
    assert false, 'uninstall_extension must fail while the extension exists';
  exception when dependent_objects_still_exist then null;
  end;
  execute format('drop extension %I', s);
  perform uninstall_extension(s);
  assert (select count(*) from available_extensions() where name = s) = 0, 'TLE is gone after uninstall';
end $$;
rollback;

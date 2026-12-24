-- ext_pg_tle verify: read-only. The TLE catalog (available versions, update
-- path, default version), the created extension at 1.0, its functions, and the
-- rows populate put in the table it created.
begin transaction read only;
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_tle' \gset
set local search_path = :psch, public;

do $$
declare
  vers text;
begin
  assert pg_has_role('postgres', 'pgtle_admin', 'member'), 'postgres is a member of pgtle_admin';

  -- TLE catalog
  assert (select default_version from available_extensions() where name = 'ts_ext_pg_tle_demo') = '1.0',
         'default version of the TLE is 1.0';
  assert (select comment from available_extensions() where name = 'ts_ext_pg_tle_demo') = 'continuity demo extension',
         'TLE comment';
  select string_agg(version, ',' order by version) into vers from available_extension_versions() where name = 'ts_ext_pg_tle_demo';
  assert vers = '1.0,1.1', 'available versions are 1.0 and 1.1, got ' || coalesce(vers, 'null');
  assert (select count(*) from extension_update_paths('ts_ext_pg_tle_demo')
           where source = '1.0' and target = '1.1' and path = '1.0--1.1') = 1,
         'update path 1.0 -> 1.1 exists';
  assert not (select superuser from available_extension_versions() where name = 'ts_ext_pg_tle_demo' and version = '1.0'),
         'the TLE does not require superuser';

  -- the created extension is a regular extension
  assert (select extversion from pg_extension where extname = 'ts_ext_pg_tle_demo') = '1.0', 'created at 1.0';
  assert (select extnamespace::regnamespace::text from pg_extension where extname = 'ts_ext_pg_tle_demo') = 'ts_ext_pg_tle', 'created in the case schema';

  -- the extension's functions
  assert ts_ext_pg_tle.greet() = 'hello from 1.0', 'greet() behaves as 1.0, got ' || ts_ext_pg_tle.greet();
  assert ts_ext_pg_tle.answer() = 41, 'answer() behaves as 1.0';
  assert (select string_agg(id || ':' || body, ',' order by id) from ts_ext_pg_tle.notes) = '1:one,2:two',
         'rows in the extension-created table';
  assert to_regprocedure('ts_ext_pg_tle.added_in_11()') is null, 'added_in_11() does not exist yet';
  assert (select count(*) from pg_depend d join pg_proc p on p.oid = d.objid and d.classid = 'pg_proc'::regclass
           where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e'
             and d.refobjid = (select oid from pg_extension where extname = 'ts_ext_pg_tle_demo')
             and p.pronamespace = 'ts_ext_pg_tle'::regnamespace and p.proname in ('greet', 'answer')) = 2,
         'greet and answer are members of the extension';
end $$;
commit;

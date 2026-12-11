-- core_role_settings verify: read-only. (1) the customer settings populate made
-- survived; (2) the platform roles' settings match the snapshot populate took.
-- Values are compared as text arrays of 'name=value', order-insensitive.
begin transaction read only;

do $$
declare
  cfg text[];
  r record;
begin
  -- customer role: role-level (all databases)
  select setconfig into cfg from pg_db_role_setting
   where setrole = 'ts_core_role_settings_r'::regrole and setdatabase = 0;
  assert cfg is not null, 'role-level settings for ts_core_role_settings_r exist';
  assert cfg @> array['work_mem=7MB', 'lock_timeout=11s'] and cardinality(cfg) = 2,
         format('role-level settings: %s', cfg);
  assert (select rolconfig @> array['work_mem=7MB'] from pg_roles where rolname = 'ts_core_role_settings_r'),
         'pg_roles.rolconfig shows work_mem=7MB';

  -- customer role in this database
  select setconfig into cfg from pg_db_role_setting
   where setrole = 'ts_core_role_settings_r'::regrole and setdatabase = (select oid from pg_database where datname = current_database());
  assert cfg = array['work_mem=9MB'], format('role-in-database settings: %s', cfg);

  -- database-level
  select setconfig into cfg from pg_db_role_setting
   where setrole = 0 and setdatabase = (select oid from pg_database where datname = current_database());
  assert cfg @> array['idle_session_timeout=7d'], format('database-level settings: %s', cfg);

  -- platform roles: unchanged since the populate snapshot (null snapshot = no settings)
  for r in select rolname, setconfig from ts_core_role_settings.snap where rolname <> '@database' order by 1 loop
    cfg := (select array(select unnest(s.setconfig) order by 1) from pg_db_role_setting s
             where s.setrole = (select oid from pg_roles where rolname = r.rolname) and s.setdatabase = 0);
    assert cfg is not distinct from r.setconfig,
           format('platform role %s settings changed: expected %s, got %s', r.rolname, r.setconfig, cfg);
  end loop;
end $$;

commit;

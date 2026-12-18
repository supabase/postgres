-- core_role_settings touch: settings can still be changed and reset through the
-- existing role/database; rolled back (ALTER ROLE/DATABASE SET is transactional).
begin;
alter role ts_core_role_settings_r set work_mem = '8MB';
alter role ts_core_role_settings_r set statement_timeout = '5s';
do $$
declare cfg text[];
begin
  select setconfig into cfg from pg_db_role_setting where setrole = 'ts_core_role_settings_r'::regrole and setdatabase = 0;
  assert cfg @> array['work_mem=8MB', 'statement_timeout=5s', 'lock_timeout=11s'],
         format('after changing role settings: %s', cfg);
end $$;
alter role ts_core_role_settings_r reset statement_timeout;
do $$
declare cfg text[];
begin
  select setconfig into cfg from pg_db_role_setting where setrole = 'ts_core_role_settings_r'::regrole and setdatabase = 0;
  assert cardinality(cfg) = 2, format('after reset: %s', cfg);
  execute format('alter database %I set idle_session_timeout = ''2d''', current_database());
  assert (select setconfig from pg_db_role_setting where setrole = 0 and setdatabase = (select oid from pg_database where datname = current_database()))
         @> array['idle_session_timeout=2d'], 'database-level setting changed';
end $$;
rollback;

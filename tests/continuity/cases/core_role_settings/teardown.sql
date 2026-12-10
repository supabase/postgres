-- core_role_settings teardown: removes the customer role and the snapshot schema,
-- and restores the database-level idle_session_timeout to its pre-populate value.
-- Safe to run twice.
do $$
declare
  prior text[];
  ran boolean;
begin
  -- touch the database-level setting only if populate ran (its '@database' row exists)
  if to_regclass('ts_core_role_settings.snap') is not null then
    -- dynamic SQL: the exists() must not be planned when the snap table is absent
    execute 'select setconfig, true from ts_core_role_settings.snap where rolname = ''@database'''
       into prior, ran;
    if coalesce(ran, false) then
      execute format('alter database %I reset idle_session_timeout', current_database());
      if cardinality(prior) > 0 then
        execute format('alter database %I set idle_session_timeout = %L', current_database(),
                       substring(prior[1] from '=(.*)$'));
      end if;
    end if;
  end if;
  drop schema if exists ts_core_role_settings cascade;
  if exists (select 1 from pg_roles where rolname = 'ts_core_role_settings_r') then
    alter role ts_core_role_settings_r reset all;
    execute format('alter role ts_core_role_settings_r in database %I reset all', current_database());
    drop role ts_core_role_settings_r;
  end if;
end $$;

-- core_preload_libs exercise: what the postmaster preloads, and the GUC
-- allowlist supautils enforces for postgres. Read/SET only; the SETs are
-- transaction-local and rolled back.
--
-- Expected set follows ansible/files/postgresql_config/postgresql.conf.j2, minus
-- what the published images disagree on: timescaledb is preloaded on the PG15
-- image only, so it is not asserted.
begin;

do $$
declare
  libs text[] := string_to_array(replace(current_setting('shared_preload_libraries'), ' ', ''), ',');
  want text;
begin
  foreach want in array array['pg_stat_statements', 'pgaudit', 'plpgsql', 'plpgsql_check', 'pg_cron', 'pg_net',
                              'pgsodium', 'auto_explain', 'pg_tle', 'plan_filter', 'supabase_vault'] loop
    assert want = any (libs), format('%s must be in shared_preload_libraries, got %s', want, libs);
  end loop;
  -- supautils is loaded per session (it is what enforces the GUC allowlist below)
  assert 'supautils' = any (string_to_array(replace(current_setting('session_preload_libraries'), ' ', ''), ',')),
         format('supautils must be in session_preload_libraries, got %s', current_setting('session_preload_libraries'));
end $$;

-- allowlisted GUCs (supautils.privileged_role_allowed_configs): postgres may set them
do $$
declare
  kv text[];
  pair text[][] := array[
    ['log_min_duration_statement', '5s'],
    ['log_statement', 'ddl'],
    ['track_functions', 'all'],
    ['pgaudit.log', 'ddl'],
    ['session_replication_role', 'replica'],
    ['auto_explain.log_min_duration', '1s'],
    ['safeupdate.enabled', 'off']];
  i int;
  got text;
begin
  for i in 1 .. array_length(pair, 1) loop
    kv := array[pair[i][1], pair[i][2]];
    -- SET statement, not set_config(): supautils only intercepts the former (see report)
    execute format('set local %s = %L', kv[1], kv[2]);
    got := current_setting(kv[1]);
    assert got = kv[2],
           format('postgres could set %s = %s but reads back %s', kv[1], kv[2], got);
  end loop;
end $$;

-- a superuser-only GUC outside the allowlist must be rejected
do $$
begin
  begin
    execute 'set local log_parser_stats = on';
    raise exception 'postgres must not be able to set log_parser_stats';
  exception when insufficient_privilege then null;
  end;
  begin
    execute 'set local log_statement_sample_rate = 0.5';
    raise exception 'postgres must not be able to set log_statement_sample_rate';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;

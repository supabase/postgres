-- ext_pg_stat_monitor exercise. pg_stat_monitor only works when it is in
-- shared_preload_libraries. The published images ship the extension
-- but do NOT preload it, in which case its view errors; this file then
-- asserts that documented state instead (and flips to the functional checks
-- by itself the day the library is preloaded). setup creates the extension.
-- Never calls pg_stat_monitor_reset(): it clears every session's statistics.
select current_setting('shared_preload_libraries') ~ '(^|[ ,])pg_stat_monitor($|[ ,])' as preloaded \gset

\if :preloaded
select format('create temp table tsx_pgsm_%s (a int)', pg_backend_pid()) \gexec
select format('insert into tsx_pgsm_%s values (1)', pg_backend_pid()) \gexec
-- the same text three times: one shape whether or not normalization is on
select format('select count(*) from tsx_pgsm_%s where a = 1', pg_backend_pid()) from generate_series(1, 3) \gexec

do $$
declare
  r record;
  p text := pg_backend_pid()::text;
begin
  -- the view exposes what customers query
  perform bucket, userid, username, dbid, datname, queryid, toplevel, query, calls, total_exec_time, min_exec_time,
          max_exec_time, mean_exec_time, rows, shared_blks_hit, shared_blks_read, cmd_type_text, bucket_done
     from pg_stat_monitor limit 1;

  select sum(calls) as calls, sum(rows) as rows, count(distinct queryid) as ids, bool_and(toplevel) as top,
         min(cmd_type_text) as cmd, bool_and(username = current_user) as mine, bool_and(datname = current_database()) as db
    into r
    from pg_stat_monitor
   where query like 'select count(*) from tsx_pgsm_' || p || ' where a = %';
  assert r.calls = 3, 'three runs of one query are counted as 3 calls, got ' || coalesce(r.calls::text, 'no entry');
  assert r.rows = 3, 'one row returned per run, got ' || r.rows;
  assert r.ids = 1, 'one queryid for one statement shape, got ' || r.ids;
  assert r.top and r.mine and r.db, 'entry is top-level, ours, and for this database';
  assert r.cmd = 'SELECT', 'cmd_type_text is SELECT, got ' || r.cmd;
  assert (select total_exec_time from pg_stat_monitor where query like 'select count(*) from tsx_pgsm_' || p || ' where a = %' limit 1) >= 0,
    'timings are non-negative';
end $$;
\else
\echo continuity: ext_pg_stat_monitor: not preloaded, checking the documented not-loaded behavior
do $$
begin
  assert exists (select 1 from pg_extension where extname = 'pg_stat_monitor'), 'pg_stat_monitor extension is installed';
  begin
    perform count(*) from pg_stat_monitor;
    raise exception 'pg_stat_monitor view must fail while the library is not preloaded';
  exception when others then
    assert sqlerrm like '%shared_preload_libraries%', 'not-preloaded error names shared_preload_libraries, got ' || sqlerrm;
  end;
end $$;
\endif

-- ext_auto_explain exercise: auto_explain is a preloaded library, no
-- extension and no SQL objects. core_preload_libs already checks it is
-- preloaded and that auto_explain.log_min_duration is allowlisted, so this
-- covers the other session GUCs and that queries still run correctly with the
-- hook logging everything (log_min_duration = 0, analyze, nested statements).
-- The plans go to the server log, which SQL cannot read.
begin;
do $$
declare
  pair text[];
  pairs text[][] := array[['log_analyze', 'on'], ['log_buffers', 'on'], ['log_timing', 'off'],
                          ['log_verbose', 'on'], ['log_triggers', 'on'], ['log_nested_statements', 'on'],
                          ['log_format', 'json'], ['log_min_duration', '0'], ['sample_rate', '1']];
  i int;
begin
  for i in 1 .. array_length(pairs, 1) loop
    pair := array[pairs[i][1], pairs[i][2]];
    execute format('set local auto_explain.%s = %L', pair[1], pair[2]);
    assert current_setting('auto_explain.' || pair[1]) = pair[2],
      format('auto_explain.%s = %s reads back as %s', pair[1], pair[2], current_setting('auto_explain.' || pair[1]));
  end loop;
end $$;

select format('create table tsx_ext_auto_explain_%s (id int primary key, v int)', pg_backend_pid()) \gexec
select format('create function tsx_ext_auto_explain_%s_f() returns bigint language plpgsql as $f$ begin return (select sum(v) from tsx_ext_auto_explain_%s where id > 10); end $f$',
              pg_backend_pid(), pg_backend_pid()) \gexec
select format('insert into tsx_ext_auto_explain_%s select i, i from generate_series(1, 100) i', pg_backend_pid()) \gexec

do $$
declare t text := 'tsx_ext_auto_explain_' || pg_backend_pid(); got bigint;
begin
  -- nested statement inside a function, plus a join, run under the hook
  execute format('select %I_f()', t) into got;
  assert got = 4995, 'nested query result under auto_explain, expected 4995, got ' || got;
  execute format('select count(*) from %I a join %I b using (id) where a.v %% 3 = 0', t, t) into got;
  assert got = 33, 'join result under auto_explain, expected 33, got ' || got;
  -- an erroring statement still raises its own error
  begin
    execute format('insert into %I values (1, 1)', t);
    raise exception 'duplicate key must still be raised';
  exception when unique_violation then null;
  end;
end $$;
rollback;

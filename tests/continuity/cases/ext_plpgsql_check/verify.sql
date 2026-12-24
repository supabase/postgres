-- ext_plpgsql_check verify: read-only. The static checker still analyses the
-- functions created in setup, with the same findings. Only sqlstate, level,
-- lineno, statement and message are compared (not the context/detail text).
begin transaction read only;
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'plpgsql_check' \gset
set local search_path = :psch, public;

do $$
declare
  r record;
  n int;
begin
  -- the functions themselves still run
  assert ts_ext_plpgsql_check.good(1) = 10, 'good(1) = 10';
  assert ts_ext_plpgsql_check.good(99) = 0, 'good(99) = 0';

  -- clean function: no findings
  select count(*) into n from plpgsql_check_function_tb('ts_ext_plpgsql_check.good(int)');
  assert n = 0, 'good() has no findings, got ' || n;
  assert not exists (select 1 from plpgsql_check_function('ts_ext_plpgsql_check.good(int)')), 'good() text format is empty';

  -- undefined column
  select * into r from plpgsql_check_function_tb('ts_ext_plpgsql_check.bad_column(int)');
  assert found, 'bad_column() has a finding';
  assert r.level = 'error', 'level, got ' || r.level;
  assert r.sqlstate = '42703', 'sqlstate, got ' || r.sqlstate;
  assert r.message = 'column "nosuchcol" does not exist', 'message, got ' || r.message;
  assert r.lineno = 5, 'lineno, got ' || coalesce(r.lineno::text, 'null');
  assert r.statement = 'SQL statement', 'statement, got ' || r.statement;
  assert r.position = 8, 'position within the query, got ' || coalesce(r.position::text, 'null');
  assert r.query like 'select nosuchcol%', 'query text, got ' || coalesce(r.query, 'null');
  assert (select count(*) from plpgsql_check_function_tb('ts_ext_plpgsql_check.bad_column(int)')) = 1, 'exactly one finding';

  -- undefined relation
  select * into r from plpgsql_check_function_tb('ts_ext_plpgsql_check.bad_table()');
  assert r.level = 'error' and r.sqlstate = '42P01', 'bad_table level/sqlstate, got ' || r.level || '/' || r.sqlstate;
  assert r.message = 'relation "ts_ext_plpgsql_check.no_such_table" does not exist', 'bad_table message, got ' || r.message;

  -- extra warnings
  select * into r from plpgsql_check_function_tb('ts_ext_plpgsql_check.unused_variable(int)', extra_warnings := true);
  assert r.level = 'warning extra', 'unused variable level, got ' || r.level;
  assert r.message = 'never read variable "never_read"', 'unused variable message, got ' || r.message;
  assert r.statement = 'DECLARE', 'unused variable statement, got ' || r.statement;
  select count(*) into n from plpgsql_check_function_tb('ts_ext_plpgsql_check.unused_variable(int)', extra_warnings := false);
  assert n = 0, 'extra_warnings := false suppresses it, got ' || n;

  select * into r from plpgsql_check_function_tb('ts_ext_plpgsql_check.missing_return(int)', extra_warnings := true);
  assert r.sqlstate = '2F005' and r.level = 'warning extra', 'missing return sqlstate/level, got ' || r.sqlstate || '/' || r.level;
  assert r.message = 'control reached end of function without RETURN', 'missing return message, got ' || r.message;

  -- text and json formats of the same finding
  assert (select string_agg(plpgsql_check_function, E'\n') from plpgsql_check_function('ts_ext_plpgsql_check.bad_column(int)'))
         like 'error:42703:5:SQL statement:column "nosuchcol" does not exist%', 'text format of the finding';
  assert (plpgsql_check_function('ts_ext_plpgsql_check.bad_column(int)', format := 'json')::jsonb -> 'issues' -> 0 ->> 'sqlState') = '42703',
         'json format carries the sqlState';
end $$;
commit;

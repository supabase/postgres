-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available and the case's own objects are absent, report that and exit successfully
-- (conform.sh reports "n/a"). If the case schema exists, the extension was lost: fail.
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail,
       to_regnamespace('ts_ext_plv8') is not null as present \gset
\if :avail
\else
  \if :present
    do $$ begin raise exception 'continuity: ext_plv8: case objects exist but plv8 is not available on this server'; end $$;
  \endif
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 exercise: self-contained plv8 functions in a per-backend schema,
-- rolled back.
begin;
select 'tsx_ext_plv8_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', public', true);

create function fib(n int) returns bigint language plv8 immutable as $$
  var a = 0, b = 1;
  for (var i = 0; i < n; i++) { var t = a + b; a = b; b = t; }
  return a;
$$;
create function shout(s text) returns text language plv8 immutable as $$
  return s.toUpperCase() + '!';
$$;
create function pick(j jsonb) returns json language plv8 as $$
  return { keys: Object.keys(j).sort(), total: j.a + j.b };
$$;
create function bad() returns void language plv8 as $$
  plv8.execute('select * from no_such_table');
$$;
create table t (k int primary key, v text);
create function fill(n int) returns int language plv8 as $$
  for (var i = 1; i <= n; i++) plv8.execute('insert into t values ($1, $2)', [i, 'v' + i]);
  return plv8.execute('select count(*) as c from t')[0].c;
$$;

do $$
declare
  got text;
begin
  assert fib(50) = 12586269025, 'fib(50) was ' || fib(50);
  assert shout('abc') = 'ABC!', 'shout was ' || shout('abc');
  got := pick('{"b": 2, "a": 1}')::jsonb::text;
  assert got = '{"keys": ["a", "b"], "total": 3}', 'pick was ' || got;
  assert fill(5) = 5, 'plv8.execute insert loop should leave 5 rows';
  select string_agg(v, ',' order by k) into got from t;
  assert got = 'v1,v2,v3,v4,v5', 'rows written by plv8 were ' || got;
  begin
    perform bad();
    assert false, 'plv8.execute on a missing table should fail';
  exception when undefined_table then null;
  end;
end $$;
rollback;

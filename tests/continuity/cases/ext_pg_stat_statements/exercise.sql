-- ext_pg_stat_statements exercise: the extension is usable by postgres and
-- records this session's own top-level statements. Statement shapes
-- reference a temp table named for the backend pid: the queryid jumble
-- ignores column aliases, but it includes the relation, so concurrent runs
-- never share an entry. Other roles' statistics are never asserted on, and
-- only this run's own entries are reset (by queryid), never the global
-- statistics.
create schema if not exists extensions;
create extension if not exists pg_stat_statements with schema extensions;
set search_path = public, extensions;

-- preloaded, so statements are tracked at all; the view is readable
do $$
begin
  assert current_setting('shared_preload_libraries') like '%pg_stat_statements%',
    'pg_stat_statements is in shared_preload_libraries, got ' || current_setting('shared_preload_libraries');
  assert current_setting('pg_stat_statements.track') in ('top', 'all'),
    'statement tracking is on, track = ' || current_setting('pg_stat_statements.track');
  perform count(*) from pg_stat_statements;
  perform * from pg_stat_statements_info();
end $$;

select format('create temp table tsx_pgss_%s (a int)', pg_backend_pid()) \gexec

-- the same statement shape with different constants shares one queryid; a
-- different shape gets its own. They must run as top-level statements.
select format('select count(*) from tsx_pgss_%s where a = %s', pg_backend_pid(), i)
  from generate_series(1, 3) as g (i) \gexec
select format('select a, 1 as other from tsx_pgss_%s where a = %s', pg_backend_pid(), 7) \gexec

do $$
declare
  p text := pg_backend_pid()::text;
  uid oid := (select oid from pg_roles where rolname = current_user);
  did oid := (select oid from pg_database where datname = current_database());
  r record;
  n int;
begin
  select count(distinct queryid) as ids, sum(calls) as calls, min(queryid) as qid into r
    from pg_stat_statements
   where query = 'select count(*) from tsx_pgss_' || p || ' where a = $1' and userid = uid and dbid = did;
  assert r.ids = 1, 'three runs of one normalized query share a single queryid, got ' || r.ids;
  assert r.calls = 3, 'calls recorded for the normalized query: expected 3, got ' || r.calls;
  perform set_config('ts.qid', r.qid::text, false);

  select count(*) into n from pg_stat_statements
   where query = 'select a, $1 as other from tsx_pgss_' || p || ' where a = $2'
     and userid = uid and dbid = did and queryid <> r.qid;
  assert n = 1, 'a different statement shape has its own queryid, got ' || n || ' entries';
end $$;

-- the same shape, run again in this session, keeps its queryid
select format('select count(*) from tsx_pgss_%s where a = %s', pg_backend_pid(), 99) \gexec
do $$
declare
  n int;
begin
  select calls into n from pg_stat_statements
   where queryid = current_setting('ts.qid')::bigint
     and userid = (select oid from pg_roles where rolname = current_user)
     and dbid = (select oid from pg_database where datname = current_database());
  assert n = 4, 'queryid stable for the same normalized query within a session; fourth run counted on the same entry, calls = ' || coalesce(n::text, 'no entry');
end $$;

-- postgres may reset statistics: a targeted reset of just this run's entries.
-- (Return type differs by version: void before 17, timestamptz from 17.)
do $$
declare
  n int;
begin
  perform pg_stat_statements_reset(
    (select oid from pg_roles where rolname = current_user),
    (select oid from pg_database where datname = current_database()),
    current_setting('ts.qid')::bigint);
  select count(*) into n from pg_stat_statements
   where queryid = current_setting('ts.qid')::bigint
     and userid = (select oid from pg_roles where rolname = current_user)
     and dbid = (select oid from pg_database where datname = current_database());
  assert n = 0, 'targeted pg_stat_statements_reset removed the entry, entries left: ' || n;
end $$;

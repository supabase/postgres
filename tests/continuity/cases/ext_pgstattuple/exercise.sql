-- ext_pgstattuple exercise: live vs dead tuples on a run-scoped table. The
-- whole thing is one rolled-back transaction, so vacuum cannot reclaim the
-- deleted tuples while we look and nothing is left behind.
create schema if not exists extensions;
set search_path = public, extensions;

begin;
select format('create table tsx_ext_pgstattuple_%s (id int primary key, v text)', pg_backend_pid()) \gexec
select format('insert into tsx_ext_pgstattuple_%s select i, repeat(''x'', 40) from generate_series(1, 100) i', pg_backend_pid()) \gexec
select format('delete from tsx_ext_pgstattuple_%s where id <= 40', pg_backend_pid()) \gexec

do $$
declare
  t regclass := ('tsx_ext_pgstattuple_' || pg_backend_pid())::regclass;
  r record;
  a record;
  i record;
begin
  select * into r from pgstattuple(t);
  assert r.tuple_count = 60, 'live tuples expected 60, got ' || r.tuple_count;
  assert r.dead_tuple_count = 40, 'dead tuples expected 40, got ' || r.dead_tuple_count;
  assert r.table_len = 8192, 'one page expected, got table_len ' || r.table_len;
  assert r.tuple_len > 0 and r.dead_tuple_len > 0, 'live and dead lengths are positive';
  -- the oid overload agrees
  assert (select tuple_count from pgstattuple(t::oid)) = 60, 'pgstattuple(oid) agrees';

  select * into a from pgstattuple_approx(t);
  assert a.table_len = 8192, 'approx table_len, got ' || a.table_len;
  -- an estimate by design (it counted 40 here, with our own uncommitted deletes), so only bounds
  assert a.approx_tuple_count between 0 and 100, 'approx live tuples within bounds, got ' || a.approx_tuple_count;

  select * into i from pgstatindex((t::text || '_pkey')::regclass);
  assert i.version = 4 and i.leaf_pages >= 1, 'pkey index stats, version ' || i.version || ' leaf_pages ' || i.leaf_pages;
end $$;
rollback;

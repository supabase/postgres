-- ext_pg_buffercache exercise: postgres (a pg_monitor member) can read the
-- shared buffer view, a freshly written run-scoped table shows up in it, and
-- (where the installed version has them) the summary views are consistent
-- with shared_buffers. Nothing is evicted or flushed; the table is rolled back.
create schema if not exists extensions;
create extension if not exists pg_buffercache with schema extensions;
set search_path = public, extensions;

begin;
select format('create table tsx_ext_pg_buffercache_%s as select i, repeat(''x'', 100) v from generate_series(1, 300) i', pg_backend_pid()) \gexec

do $$
declare
  t regclass := ('tsx_ext_pg_buffercache_' || pg_backend_pid())::regclass;
  nblocks bigint := pg_relation_size(t) / current_setting('block_size')::int;
  n bigint;
  r record;
begin
  assert nblocks >= 2, 'table spans at least two blocks, got ' || nblocks;
  -- structural columns are all there
  perform bufferid, relfilenode, reltablespace, reldatabase, relforknumber, relblocknumber, isdirty, usagecount, pinning_backends
    from pg_buffercache limit 1;

  select count(*) into n from pg_buffercache
   where relfilenode = pg_relation_filenode(t)
     and reldatabase = (select oid from pg_database where datname = current_database())
     and relforknumber = 0;
  assert n between 1 and nblocks, format('new table has 1..%s main-fork buffers in shared_buffers, got %s', nblocks, n);
  assert (select count(*) from pg_buffercache where isdirty and relfilenode = pg_relation_filenode(t)
            and reldatabase = (select oid from pg_database where datname = current_database())) >= 1,
    'a just-written, uncheckpointed table has dirty buffers';

  -- exact: every buffer slot is either used or unused (view added in 1.4, PG17 image)
  if exists (select 1 from pg_proc where proname = 'pg_buffercache_summary') then
    select * into r from pg_buffercache_summary();
    assert r.buffers_used + r.buffers_unused = (select setting::bigint from pg_settings where name = 'shared_buffers'),
      format('used %s + unused %s = shared_buffers', r.buffers_used, r.buffers_unused);
    assert r.buffers_used >= 1 and r.buffers_dirty >= 1, 'some buffers are used and dirty';
  end if;
end $$;
rollback;

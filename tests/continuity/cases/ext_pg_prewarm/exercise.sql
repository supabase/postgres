-- ext_pg_prewarm exercise: prewarming a run-scoped table returns exactly the
-- number of blocks loaded, for each mode that has no platform dependency
-- ('prefetch' needs posix_fadvise and is left out), block ranges are honored,
-- and bad arguments are rejected with invalid_parameter_value. Rolled back.
create schema if not exists extensions;
create extension if not exists pg_prewarm with schema extensions;
set search_path = public, extensions;

begin;
select format('create table tsx_ext_pg_prewarm_%s as select i, repeat(''x'', 100) v from generate_series(1, 600) i', pg_backend_pid()) \gexec

do $$
declare
  t regclass := ('tsx_ext_pg_prewarm_' || pg_backend_pid())::regclass;
  nblocks bigint := pg_relation_size(t) / current_setting('block_size')::int;
  n bigint;
begin
  assert nblocks >= 3, 'table spans at least three blocks, got ' || nblocks;
  assert pg_prewarm(t) = nblocks, 'default mode (buffer) loads every block: expected ' || nblocks;
  assert pg_prewarm(t, 'buffer', 'main') = nblocks, 'buffer mode, main fork';
  assert pg_prewarm(t, 'read', 'main') = nblocks, 'read mode loads every block';
  assert pg_prewarm(t, 'buffer', 'main', 0, 0) = 1, 'first_block 0, last_block 0 is one block';
  assert pg_prewarm(t, 'buffer', 'main', 1, nblocks - 1) = nblocks - 1, 'a block range is honored';
  -- the primary-key-less table has no index; prewarm an index of another table
  assert pg_prewarm('pg_class_oid_index'::regclass) >= 1, 'a catalog index prewarms at least one block';

  begin
    perform pg_prewarm(t, 'bogus');
    raise exception 'an unknown mode must be rejected';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform pg_prewarm(t, 'buffer', 'main', 0, nblocks + 100);
    raise exception 'an out-of-range last block must be rejected';
  exception when invalid_parameter_value then null;
  end;
end $$;
rollback;

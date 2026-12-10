-- ext_vector touch: writes through the populated table and its existing
-- indexes, asserts effects, then rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_vector, extensions, public;
set local ivfflat.probes = 10;
set local hnsw.ef_search = 1000;
set local enable_seqscan = off;
do $$
declare
  got int[];
begin
  -- no existing vector has both leading components 0, so the new one is the
  -- nearest neighbour of itself under L2 (ivfflat) and cosine (hnsw)
  insert into ts_ext_vector.items (id, tag, embedding) values (1001, 'new', '[0,0,9]');
  assert (select count(*) from ts_ext_vector.items) = 301, 'vector inserted';

  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <-> '[0,0,9]' limit 1) s;
  assert got = '{1001}', format('new vector is the L2 nearest neighbour through the ivfflat index; got %s', got);
  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <=> '[0,0,1]' limit 1) s;
  assert got = '{1001}', format('new vector is the cosine nearest neighbour through the hnsw index; got %s', got);

  update ts_ext_vector.items set embedding = '[0,0,8]' where id = 1001;
  assert (select embedding::text from ts_ext_vector.items where id = 1001) = '[0,0,8]', 'vector updated';
  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <-> '[0,0,8]' limit 1) s;
  assert got = '{1001}', format('updated vector found through the ivfflat index; got %s', got);
  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <=> '[0,0,1]' limit 1) s;
  assert got = '{1001}', format('updated vector found through the hnsw index; got %s', got);
  assert (select embedding <-> '[0,0,9]' from ts_ext_vector.items where id = 1001) = 1, 'distance after update';

  delete from ts_ext_vector.items where id = 1001;
  assert (select count(*) from ts_ext_vector.items) = 300, 'vector deleted';
  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <-> '[0,0,8]' limit 3) s;
  assert not (1001 = any (got)), format('deleted vector no longer found through the index; got %s', got);
  select array_agg(id) into got
    from (select id from ts_ext_vector.items order by embedding <=> '[0,0,1]' limit 3) s;
  assert not (1001 = any (got)), format('deleted vector no longer found through the hnsw index; got %s', got);
end $$;
rollback;

-- ext_vector verify: read-only; fails unless populate's vectors and setup's
-- indexes are intact. Expected answers are literals; distances are rounded
-- (3 places; 4 for cosine) so float noise cannot matter.
begin transaction read only;
set local search_path = ts_ext_vector, extensions, public;

do $$
declare
  ids bigint[];
  dist numeric[];
  idx_ids bigint[];
  seq_ids bigint[];
  plan text;
begin
  assert (select count(*) from ts_ext_vector.items) = 300, 'items has 300 rows';

  -- text output and round trip
  assert (select embedding::text from ts_ext_vector.items where id = 1) = '[0.25,1.25,5.25]', 'vector text, id 1';
  assert (select embedding::text from ts_ext_vector.items where id = 7) = '[1.75,8.75,2.25]', 'vector text, id 7';
  assert (select embedding::text from ts_ext_vector.items where id = 300) = '[75,13.75,5.25]', 'vector text, id 300';
  assert ('[1,2.5,-3]'::vector)::text = '[1,2.5,-3]', 'vector literal round trip';
  assert (select vector_dims(embedding) from ts_ext_vector.items where id = 7) = 3, 'vector_dims';
  assert vector_norm('[3,4,0]'::vector) = 5, 'vector_norm';
  assert (select avg(embedding)::text from ts_ext_vector.items) = '[37.625,9.908334,8.24]', 'avg(vector)';
  assert (select sum(embedding)::text from ts_ext_vector.items) = '[11287.5,2972.5,2472]', 'sum(vector)';
  assert (select count(*) from ts_ext_vector.items where tag = 'tag3') = 60, 'tag column';

  -- exact distance queries: indexes are switched off, because approximate
  -- indexes may return different rows (compared separately below)
  set local enable_indexscan = off; set local enable_bitmapscan = off; set local enable_seqscan = on;
  select array_agg(id order by d, id), array_agg(round(d::numeric, 3) order by d, id) into ids, dist
    from (select id, embedding <-> '[20,10,5]' as d from ts_ext_vector.items order by 2, 1 limit 5) s;
  assert ids = '{77,76,93,73,90}', format('L2 neighbours of [20,10,5]: %s', ids);
  assert dist = '{2.894,2.926,3.260,4.323,4.835}', format('L2 distances of [20,10,5]: %s', dist);

  select array_agg(id order by d, id), array_agg(round(d::numeric, 3) order by d, id) into ids, dist
    from (select id, embedding <-> '[60,3,8]' as d from ts_ext_vector.items order by 2, 1 limit 5) s;
  assert ids = '{241,238,242,225,258}', format('L2 neighbours of [60,3,8]: %s', ids);
  assert dist = '{2.151,3.082,3.849,4.257,4.670}', format('L2 distances of [60,3,8]: %s', dist);

  select array_agg(id order by d, id), array_agg(round(d::numeric, 4) order by d, id) into ids, dist
    from (select id, embedding <=> '[1,2,3]' as d from ts_ext_vector.items order by 2, 1 limit 5) s;
  assert ids = '{26,22,5,9,6}', format('cosine neighbours of [1,2,3]: %s', ids);
  assert dist = '{0.0019,0.0119,0.0125,0.0183,0.0209}', format('cosine distances of [1,2,3]: %s', dist);

  select array_agg(id order by d, id), array_agg(round(d::numeric, 3) order by d, id) into ids, dist
    from (select id, embedding <#> '[1,1,1]' as d from ts_ext_vector.items order by 2, 1 limit 5) s;
  assert ids = '{288,285,269,298,282}', format('inner product neighbours of [1,1,1]: %s', ids);
  assert dist = '{-103.250,-100.250,-99.750,-97.750,-97.250}', format('inner product distances of [1,1,1]: %s', dist);

  select array_agg(id order by d, id) into ids
    from (select id, embedding <#> '[-1,2,0.5]' as d from ts_ext_vector.items order by 2, 1 limit 5) s;
  assert ids = '{16,15,13,32,14}', format('inner product neighbours of [-1,2,0.5]: %s', ids);

  assert (select round((embedding <-> '[0,0,0]')::numeric, 3) from ts_ext_vector.items where id = 7) = 9.203, 'L2 distance to origin';

  -- both indexes still exist, are valid, and use the right access method
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam
           where i.indrelid = 'ts_ext_vector.items'::regclass and i.indisvalid and i.indisready
             and ((c.relname = 'items_hnsw_cosine_idx' and a.amname = 'hnsw')
               or (c.relname = 'items_ivfflat_l2_idx' and a.amname = 'ivfflat'))) = 2,
         'hnsw and ivfflat indexes exist, valid and ready';
  assert (select count(*) from pg_index where indrelid = 'ts_ext_vector.items'::regclass
             and indisvalid and indisready) = 3, 'three valid indexes (pkey, hnsw, ivfflat)';

  -- ivfflat (L2): an exhaustive probe (probes = lists) must equal a seq scan
  -- (seq scans are disabled so the index path is taken whenever possible)
  set local ivfflat.probes = 10;
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by d, id) into idx_ids
    from (select id, embedding <-> '[20,10,5]' as d from ts_ext_vector.items order by 2 limit 10) s;
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by d, id) into seq_ids
    from (select id, embedding <-> '[20,10,5]' as d from ts_ext_vector.items order by 2 limit 10) s;
  assert seq_ids = '{77,76,93,73,90,74,80,60,96,79}', format('seq scan L2 top 10: %s', seq_ids);
  assert idx_ids = seq_ids, format('ivfflat top 10 %s equals seq scan %s', idx_ids, seq_ids);

  -- hnsw (cosine): ef_search at its maximum on 300 rows is exact
  set local hnsw.ef_search = 1000;
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by d, id) into idx_ids
    from (select id, embedding <=> '[1,2,3]' as d from ts_ext_vector.items order by 2 limit 8) s;
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by d, id) into seq_ids
    from (select id, embedding <=> '[1,2,3]' as d from ts_ext_vector.items order by 2 limit 8) s;
  assert seq_ids[1:5] = '{26,22,5,9,6}', format('seq scan cosine top 5: %s', seq_ids[1:5]);
  assert idx_ids = seq_ids, format('hnsw top 8 %s equals seq scan %s', idx_ids, seq_ids);

  -- newer types, only when this version of the extension has them
  if exists (select 1 from pg_type where typname = 'halfvec') then
    execute $q$select ('[1.5,2,3]'::halfvec)::text$q$ into plan;
    assert plan = '[1.5,2,3]', format('halfvec round trip: %s', plan);
  end if;
end $$;

commit;

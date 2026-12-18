-- ext_vector exercise: self-contained use of pgvector on a table of its own;
-- uses nothing from setup/populate. Rolled back; safe to run concurrently
-- (the schema name carries the backend pid). The indexes are built over
-- existing rows.
begin;
select 'tsx_ext_vector_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', public, extensions', true);

create table items (id int primary key, v vector(3) not null);
insert into items
  select i, ('[' || i || ',' || (i % 10) || ',' || (i % 3) || ']')::vector
    from generate_series(1, 200) as s (i);
create index items_hnsw on items using hnsw (v vector_l2_ops);
create index items_ivf on items using ivfflat (v vector_cosine_ops) with (lists = 5);
analyze items;

set local enable_seqscan = off;
set local hnsw.ef_search = 1000;
set local ivfflat.probes = 5;

do $$
declare
  got int[];
begin
  -- hnsw, L2: [100,0,1] is a stored vector, so it is its own nearest neighbour
  select array_agg(id) into got from (select id from items order by v <-> '[100,0,1]' limit 1) s;
  assert got = '{100}', format('hnsw nearest neighbour was %s, expected 100', got);

  -- ivfflat, cosine: [7,7,1] is vector 7; an exhaustive probe finds it
  select array_agg(id) into got from (select id from items order by v <=> '[7,7,1]' limit 1) s;
  assert got = '{7}', format('ivfflat nearest neighbour was %s, expected 7', got);

  -- inserts and deletes keep both indexes correct
  insert into items values (1000, '[100.25,0,1]');
  select array_agg(id) into got from (select id from items order by v <-> '[100.25,0,1]' limit 2) s;
  assert got = '{1000,100}', format('inserted vector and its neighbour; got %s', got);
  delete from items where id = 100;
  select array_agg(id) into got from (select id from items order by v <-> '[100,0,1]' limit 1) s;
  assert got = '{1000}', format('after delete the nearest is the inserted vector; got %s', got);

  -- builtin vector arithmetic and aggregates
  assert (select ('[1,2,3]'::vector + '[1,1,1]'::vector)::text) = '[2,3,4]', 'vector addition';
  assert (select vector_dims('[1,2,3]'::vector)) = 3, 'vector_dims';
  assert (select round(l2_distance('[0,0,0]'::vector, '[3,4,0]'::vector)::numeric, 3)) = 5.000, 'l2_distance';

  -- iterative scans (pgvector 0.8+), only if this version has them
  if exists (select 1 from pg_settings where name = 'hnsw.iterative_scan') then
    set local hnsw.iterative_scan = 'strict_order';
    select array_agg(id) into got from (select id from items where id % 2 = 0 order by v <-> '[100,0,1]' limit 1) s;
    assert got = '{1000}', format('filtered nearest neighbour; got %s', got);
  end if;
end $$;
rollback;

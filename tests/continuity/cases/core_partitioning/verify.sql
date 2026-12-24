-- core_partitioning verify: read-only. Rows must live in the partitions the
-- bounds say (counted via tableoid, using the stable partition names), the
-- bounds/strategies must be intact, and queries must return the right rows
-- whether or not partition pruning is used. Pruning is judged by RESULTS only
-- (never EXPLAIN). Hash routing is asserted with literal per-partition ids:
-- hash partitioning is meant to be stable across versions and platforms, so a
-- change here would mean rows are in the wrong partition.
begin transaction read only;
set local search_path to ts_core_partitioning, public, extensions;

-- structure
do $$
begin
  assert (select array_agg(partstrat::text order by partrelid::regclass::text) from pg_partitioned_table
           where partrelid in ('events'::regclass, 'regions'::regclass, 'sessions'::regclass, 'readings'::regclass)) = '{r,r,l,h}',
         'partition strategies events=r readings=r regions=l sessions=h';
  assert (select count(*) from pg_inherits where inhparent = 'events'::regclass) = 4, 'events has 4 partitions (q1, q2, q3, default)';
  assert (select count(*) from pg_inherits where inhparent = 'sessions'::regclass) = 4, 'sessions has 4 hash partitions';
  assert (select pg_get_expr(relpartbound, oid) from pg_class where oid = 'events_2024q3'::regclass)
         = 'FOR VALUES FROM (''2024-07-01'') TO (''2024-10-01'')', 'attached partition keeps its bound';
  assert (select pg_get_expr(relpartbound, oid) from pg_class where oid = 'events_other'::regclass) = 'DEFAULT', 'default partition';
  assert (select pg_get_expr(relpartbound, oid) from pg_class where oid = 'regions_eu'::regclass) = 'FOR VALUES IN (''de'', ''fr'', ''es'')', 'list bound';
  assert (select pg_get_expr(relpartbound, oid) from pg_class where oid = 'sessions_p3'::regclass) = 'FOR VALUES WITH (modulus 4, remainder 3)', 'hash bound';
  assert (select pg_get_expr(relpartbound, oid) from pg_class where oid = 'readings_b'::regclass) = 'FOR VALUES FROM (1, 50) TO (2, 1)', 'multi-column range bound';
  assert (select relispartition from pg_class where oid = 'events_2024q3'::regclass), 'q3 is attached';
  assert exists (select 1 from pg_index where indrelid = 'events'::regclass and indisprimary), 'events keeps its primary key';
end $$;

-- routing: per-partition membership (names are stable)
do $$
declare
  r text;
begin
  select string_agg(c.relname || '=' || ids, ' ' order by c.relname) into r
    from (select tableoid, string_agg(id::text, ',' order by id, created) ids from events group by tableoid) e
    join pg_class c on c.oid = e.tableoid;
  assert r = 'events_2024q1=1,2,10 events_2024q2=1,3,4 events_2024q3=5,6 events_other=7,8,9', 'events routing, got ' || r;

  select string_agg(c.relname || '=' || ids, ' ' order by c.relname) into r
    from (select tableoid, string_agg(id::text, ',' order by id) ids from regions group by tableoid) e
    join pg_class c on c.oid = e.tableoid;
  assert r = 'regions_eu=1,2,3 regions_na=4,5,6', 'regions routing, got ' || r;

  select string_agg(c.relname || '=' || ids, ' ' order by c.relname) into r
    from (select tableoid, string_agg(id::text, ',' order by id) ids from sessions group by tableoid) e
    join pg_class c on c.oid = e.tableoid;
  assert r = 'sessions_p0=1,12,14,16,17,26,28,30,32,34 sessions_p1=3,5,8,9,11,19,20,21,31,35,36,37,38 sessions_p2=2,13,18,23,25,27,39 sessions_p3=4,6,7,10,15,22,24,29,33,40',
         'hash routing, got ' || r;

  select string_agg(c.relname || '=' || ids, ' ' order by c.relname) into r
    from (select tableoid, string_agg(site || '/' || day, ',' order by site, day) ids from readings group by tableoid) e
    join pg_class c on c.oid = e.tableoid;
  assert r = 'readings_a=1/1,1/49 readings_b=1/50,1/99 readings_c=2/1,2/49', 'multi-column routing, got ' || r;

  -- every row also satisfies its own partition's constraint when read through the parent
  assert (select count(*) from events) = 11 and (select count(*) from sessions) = 40 and (select count(*) from regions) = 6
         and (select count(*) from readings) = 6, 'row totals';
end $$;

-- pruning: literal answers, then the same answers with pruning off
do $$
declare
  on_r text;
  off_r text;
  d date;
  k int := 1;
begin
  assert (select array_agg(id order by id) from events where created = '2024-04-01') = '{3}', 'point query on a lower bound';
  assert (select array_agg(id order by id) from events where created = '2024-03-31') = '{2}', 'point query on the day before a bound';
  assert (select array_agg(id order by id) from events where created >= '2024-04-01' and created < '2024-07-01') = '{1,3,4}', 'range query = exactly q2';
  assert (select array_agg(id order by id) from events where created < '2024-01-01') = '{7}', 'query below all bounds must still read the default partition';
  assert (select array_agg(id order by id) from events where created > '2024-09-30') = '{8,9}', 'query above q3 must still read the default partition';
  assert (select array_agg(id order by id) from events where created between '2024-03-31' and '2024-04-01') = '{2,3}', 'query straddling q1/q2';
  assert (select array_agg(id order by id) from events where created = any ('{2024-01-01,2024-07-01,2025-01-01}')) = '{1,5,9}', 'ANY(array) across q1, q3 and default';
  assert (select array_agg(id order by id) from events where created = '2024-05-05' and id = 1) = '{1}', 'full key lookup';
  assert (select array_agg(id order by id) from regions where region = 'us') = '{4,6}', 'list pruning';
  assert (select array_agg(id order by id) from regions where region in ('de', 'ca')) = '{1,5}', 'list IN across partitions';
  assert (select array_agg(id order by id) from regions where region = 'jp') is null, 'list: no rows for a value without a partition';
  assert (select array_agg(id order by id) from sessions where id = 22) = '{22}', 'hash pruning on equality';
  assert (select count(*) from sessions where id in (1, 2, 3, 4)) = 4, 'hash IN across partitions';
  assert (select array_agg(site || '/' || day order by site, day) from readings where site = 1 and day >= 50) = '{1/50,1/99}',
         'multi-column range: site = 1 and day >= 50';
  assert (select array_agg(site || '/' || day order by site, day) from readings where day = 1) = '{1/1,2/1}',
         'multi-column range: condition on the second key column only';
  assert (select array_agg(site || '/' || day order by site, day) from readings where site >= 2) = '{2/1,2/49}', 'multi-column range: site >= 2';
  assert (select array_agg(site || '/' || day order by site, day) from readings where site = 1 and day > 49 and day < 99) = '{1/50}', 'multi-column range straddling readings_b';

  -- generic (parameterized) plans use run-time pruning: must agree too.
  -- plpgsql variables become parameters, and force_generic_plan makes the plan generic.
  perform set_config('plan_cache_mode', 'force_generic_plan', true);
  d := '2024-07-01';
  select string_agg(id::text, ',' order by id, created) into on_r from events where created = d;
  assert on_r = '5', 'generic plan, point query, got ' || coalesce(on_r, 'null');
  d := '2023-12-31';
  select string_agg(id::text, ',' order by id, created) into on_r from events where created = d;
  assert on_r = '7', 'generic plan, default partition, got ' || coalesce(on_r, 'null');
  d := '2024-07-01';
  select string_agg(id::text, ',' order by id, created) into on_r from events where created >= d;
  assert on_r = '5,6,8,9', 'generic plan, open range, got ' || coalesce(on_r, 'null');
  select string_agg(site || '/' || day, ',' order by site, day) into on_r from readings where site = k and day >= k * 25;
  assert on_r = '1/49,1/50,1/99', 'generic plan, multi-column (k = 1), got ' || coalesce(on_r, 'null');
  perform set_config('plan_cache_mode', 'auto', true);

  -- pruning on vs off: results must be identical
  select string_agg(id::text || '@' || created, ',' order by id, created) into on_r from events where created >= '2024-02-15' and created < '2024-08-01';
  perform set_config('enable_partition_pruning', 'off', true);
  select string_agg(id::text || '@' || created, ',' order by id, created) into off_r from events where created >= '2024-02-15' and created < '2024-08-01';
  assert on_r = off_r, format('pruning changed results: on=%s off=%s', on_r, off_r);
  assert on_r = '1@2024-05-05,2@2024-03-31,3@2024-04-01,4@2024-06-30,5@2024-07-01,10@2024-02-29', 'cross-partition range, got ' || on_r;
  select count(*) into off_r from readings where site = 1;
  assert off_r = '4', 'unpruned readings site=1';
  perform set_config('enable_partition_pruning', 'on', true);
end $$;

-- joins and aggregates across partitions
do $$
begin
  assert (select sum(amount) from regions) = 210.00, 'sum across list partitions';
  assert (select count(*) from events e join regions r on r.id = e.id) = 7, 'join partitioned to partitioned (events ids 1,2,3,4,5,6 plus second id 1)';
  assert (select count(*) from events e where exists (select 1 from sessions s where s.id = e.id)) = 11, 'semi-join to hash partitioned';
  assert (select array_agg(kind order by kind) from (select kind from events group by kind) k) = '{a,b,c}', 'index on partitioned column (kind) answers group-by';
  assert (select array_agg(id order by id) from events where kind = 'c') = '{4,9,10}', 'partitioned secondary index lookup';
end $$;

commit;

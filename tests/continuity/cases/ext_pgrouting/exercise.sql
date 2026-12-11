-- ext_pgrouting exercise: algorithms on a scratch network built from a
-- temporary table; nothing persists, safe to run concurrently.
begin;
create temp table e (id int, source int, target int, cost float8, reverse_cost float8) on commit drop;
-- a 2 x 3 grid with unit costs plus one expensive diagonal
insert into e values
  (1, 1, 2, 1, 1), (2, 2, 3, 1, 1), (3, 4, 5, 1, 1), (4, 5, 6, 1, 1),
  (5, 1, 4, 1, 1), (6, 2, 5, 1, 1), (7, 3, 6, 1, 1), (8, 1, 6, 9, 9);
set local search_path = extensions, public;

do $$
declare
  q constant text := 'select id, source, target, cost, reverse_cost from e';
  got text;
begin
  assert (select pgr_version() is not null), 'pgr_version callable';
  assert (select max(agg_cost) from pgr_dijkstra(q, 1, 6, false)) = 3, 'dijkstra cost 1 -> 6 across the grid';
  assert (select count(*) from pgr_dijkstra(q, 1, 6, false)) = 4, 'path has four vertices';

  select string_agg(start_vid || '>' || end_vid || '=' || agg_cost, ' ' order by start_vid, end_vid) into got
    from pgr_dijkstracost(q, array[1, 3], array[4, 6], false);
  assert got = '1>4=1 1>6=3 3>4=3 3>6=1', 'cost matrix, got ' || got;

  -- spanning tree weight of the whole grid (7 unit edges join 6 nodes with 5; the diagonal never wins)
  assert (select sum(cost) from pgr_kruskal('select id, source, target, cost from e')) = 5, 'minimum spanning tree weight is 5';
  assert (select count(*) from pgr_primdfs('select id, source, target, cost from e', 1)) >= 5, 'prim traversal reaches all vertices';

  -- strongly connected components with one one-way edge
  assert (select count(distinct component) from pgr_strongcomponents('select id, source, target, cost, reverse_cost from (values (1, 1, 2, 1.0, -1.0), (2, 2, 3, 1.0, 1.0)) as t (id, source, target, cost, reverse_cost)')) = 2,
         'a one-way edge breaks strong connectivity (vertex 1 vs {2,3})';
  assert (select count(distinct component) from pgr_connectedcomponents(q)) = 1, 'grid is connected';

  -- k shortest paths: the cheapest two routes 1 -> 6 differ
  assert (select count(distinct path_id) from pgr_ksp(q, 1, 6, 2, directed => false)) = 2, 'ksp finds two paths';
  assert (select max(agg_cost) from pgr_ksp(q, 1, 6, 1, directed => false)) = 3, 'ksp best path costs 3';

end $$;
rollback;

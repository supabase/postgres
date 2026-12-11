-- ext_pgrouting verify: read-only. Shortest paths, cost matrices and
-- components over the populated network, with fixed expected costs.
begin transaction read only;
set local search_path = ts_ext_pgrouting, extensions, public;

do $$
declare
  q  constant text := 'select id, source, target, cost, reverse_cost from ts_ext_pgrouting.edges';
  qa constant text := 'select id, source, target, cost, reverse_cost, st_x(st_startpoint(geom)) as x1, st_y(st_startpoint(geom)) as y1, '
                      'st_x(st_endpoint(geom)) as x2, st_y(st_endpoint(geom)) as y2 from ts_ext_pgrouting.edges';
  got text;
begin
  assert (select count(*) from ts_ext_pgrouting.edges) = 9, 'nine edges';
  assert (select st_astext(geom) from ts_ext_pgrouting.edges where id = 8) = 'LINESTRING(0 0,2 1)', 'edge geometry';

  -- directed shortest path 1 -> 6: 1-2-5-6 via the one-way edge 7, cost 3
  select string_agg(node || '/' || edge || '/' || cost || '/' || agg_cost, ' ' order by path_seq) into got from pgr_dijkstra(q, 1, 6, true);
  assert got = '1/1/1/0 2/7/1/1 5/5/1/2 6/-1/0/3', 'dijkstra 1 -> 6, got ' || coalesce(got, 'null');

  -- 6 -> 1 cannot use the one-way edge backwards: 6-5-4-1, cost 4
  select string_agg(node || '/' || edge || '/' || cost || '/' || agg_cost, ' ' order by path_seq) into got from pgr_dijkstra(q, 6, 1, true);
  assert got = '6/5/1/0 5/4/1/1 4/3/2/2 1/-1/0/4', 'dijkstra 6 -> 1, got ' || coalesce(got, 'null');

  -- undirected: edge 7 may be used both ways, so 6 -> 1 is 6-5-2-1 (cost 3)
  select string_agg(node || '/' || edge, ' ' order by path_seq) into got from pgr_dijkstra('select id, source, target, cost from ts_ext_pgrouting.edges', 6, 1, false);
  assert got = '6/5 5/7 2/1 1/-1', 'undirected dijkstra 6 -> 1, got ' || coalesce(got, 'null');

  -- unreachable: different component
  assert (select count(*) from pgr_dijkstra(q, 1, 7, true)) = 0, 'no path to another component';

  -- cost matrix, many to many
  select string_agg(start_vid || '>' || end_vid || '=' || agg_cost, ' ' order by start_vid, end_vid) into got
    from pgr_dijkstracost(q, array[1, 5], array[3, 6], true);
  assert got = '1>3=2 1>6=3 5>3=5 5>6=1', 'dijkstracost, got ' || coalesce(got, 'null');

  -- other algorithms agree on the same path
  select string_agg(node::text, '-' order by path_seq) into got from pgr_astar(qa, 1, 6, true);
  assert got = '1-2-5-6', 'astar 1 -> 6, got ' || coalesce(got, 'null');
  select string_agg(node::text, '-' order by path_seq) into got from pgr_bddijkstra(q, 1, 6, true);
  assert got = '1-2-5-6', 'bddijkstra 1 -> 6, got ' || coalesce(got, 'null');

  -- components
  select string_agg(component || ':' || node, ' ' order by node) into got from pgr_connectedcomponents(q);
  assert got = '1:1 1:2 1:3 1:4 1:5 1:6 7:7 7:8', 'connected components, got ' || coalesce(got, 'null');

  -- pgrouting joined back to PostGIS geometry: the length of the 1 -> 6 path
  assert (select round(sum(st_length(e.geom))::numeric, 6)
            from pgr_dijkstra(q, 1, 6, true) d join ts_ext_pgrouting.edges e on e.id = d.edge) = 3.000000, 'planar length of the path';
  assert (select st_astext(st_linemerge(st_collect(e.geom order by d.path_seq)))
            from pgr_dijkstra(q, 1, 6, true) d join ts_ext_pgrouting.edges e on e.id = d.edge) = 'LINESTRING(0 0,1 0,1 1,2 1)', 'path geometry';
end $$;

commit;

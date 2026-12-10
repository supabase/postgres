-- ext_pgrouting touch: edit the network and see routes change; rolled back so
-- verify.sql still passes.
begin;
set local search_path = ts_ext_pgrouting, extensions, public;
do $$
declare
  q constant text := 'select id, source, target, cost, reverse_cost from ts_ext_pgrouting.edges';
  got text;
begin
  insert into ts_ext_pgrouting.edges values (10, 1, 6, 1.5, 1.5, 'SRID=4326;LINESTRING(0 0,2 1)');
  select string_agg(node || '/' || edge || '/' || agg_cost, ' ' order by path_seq) into got from pgr_dijkstra(q, 1, 6, true);
  assert got = '1/10/0 6/-1/1.5', 'new shortcut is used, got ' || coalesce(got, 'null');

  update ts_ext_pgrouting.edges set cost = 100, reverse_cost = 100 where id = 10;
  select string_agg(node::text, '-' order by path_seq) into got from pgr_dijkstra(q, 1, 6, true);
  assert got = '1-2-5-6', 'expensive shortcut is not used, got ' || coalesce(got, 'null');

  -- closing edge 7 (negative cost both ways) forces 1 -> 6 through 4: 1-4-5-6, cost 4
  update ts_ext_pgrouting.edges set cost = -1 where id = 7;
  select string_agg(node || '/' || agg_cost, ' ' order by path_seq) into got from pgr_dijkstra(q, 1, 6, true);
  assert got = '1/0 4/2 5/3 6/4', 'path avoids the closed edge, got ' || coalesce(got, 'null');

  -- connecting the two components
  insert into ts_ext_pgrouting.edges values (11, 6, 7, 1, 1, 'SRID=4326;LINESTRING(2 1,10 10)');
  assert (select max(agg_cost) from pgr_dijkstra(q, 1, 8, true)) = 6, 'component bridge makes 8 reachable at cost 6';
  assert (select count(distinct component) from pgr_connectedcomponents(q)) = 1, 'one component after the bridge';
  delete from ts_ext_pgrouting.edges where id in (10, 11);
end $$;
rollback;

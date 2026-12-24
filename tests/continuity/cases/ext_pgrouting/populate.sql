-- ext_pgrouting populate: a small road network. Vertices sit on a grid:
--   4 --- 5 --- 6        7 --- 8   (separate component)
--   |     |     |
--   1 --- 2 --- 3
-- 1=(0,0) 2=(1,0) 3=(2,0) 4=(0,1) 5=(1,1) 6=(2,1) 7=(10,10) 8=(11,10)
-- edge 7 (2->5) is one-way; edge 8 is a long direct road 1 <-> 6; costs are
-- chosen so every shortest path is unique.
set search_path = ts_ext_pgrouting, extensions, public;

insert into ts_ext_pgrouting.edges (id, source, target, cost, reverse_cost, geom) values
  (1, 1, 2,  1,  1, 'SRID=4326;LINESTRING(0 0,1 0)'),
  (2, 2, 3,  1,  1, 'SRID=4326;LINESTRING(1 0,2 0)'),
  (3, 1, 4,  2,  2, 'SRID=4326;LINESTRING(0 0,0 1)'),
  (4, 4, 5,  1,  1, 'SRID=4326;LINESTRING(0 1,1 1)'),
  (5, 5, 6,  1,  1, 'SRID=4326;LINESTRING(1 1,2 1)'),
  (6, 3, 6,  5,  5, 'SRID=4326;LINESTRING(2 0,2 1)'),
  (7, 2, 5,  1, -1, 'SRID=4326;LINESTRING(1 0,1 1)'),
  (8, 1, 6, 10, 10, 'SRID=4326;LINESTRING(0 0,2 1)'),
  (9, 7, 8,  1,  1, 'SRID=4326;LINESTRING(10 10,11 10)');

-- PostGIS as used by the customer role (`postgres`).
-- Six fixed US cities as geometry points with GiST indexes.
-- Checks indexes are used and supporting libraries are linked.

begin;

set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(13);

set session authorization postgres;

create extension postgis;

create table cities (
  id int primary key,
  name text not null,
  geom geometry (point, 4326) not null
);

insert into cities values
  (1, 'New York', st_setsrid(st_makepoint(-74.006, 40.7128), 4326)),
  (2, 'Newark', st_setsrid(st_makepoint(-74.1724, 40.7357), 4326)),
  (3, 'Philadelphia', st_setsrid(st_makepoint(-75.1652, 39.9526), 4326)),
  (4, 'Boston', st_setsrid(st_makepoint(-71.0589, 42.3601), 4326)),
  (5, 'Washington', st_setsrid(st_makepoint(-77.0369, 38.9072), 4326)),
  (6, 'Los Angeles', st_setsrid(st_makepoint(-118.2437, 34.0522), 4326));

create index idx_cities_geom on cities using gist (geom);
-- Geography queries need an index on the cast expression.
create index idx_cities_geog on cities using gist ((geom::geography));
analyze cities;

-- EXPLAIN output as a single text value, to check which index the plan uses.
create function pg_temp.plan_of(q text) returns text
language plpgsql as $$
declare
  line text;
  result text := '';
begin
  for line in execute 'explain (costs off) ' || q loop
    result := result || line || E'\n';
  end loop;
  return result;
end;
$$;

set local enable_seqscan = off;
set local enable_bitmapscan = off;

select ok(
  pg_temp.plan_of($$select id from cities where geom && st_makeenvelope(-74.5, 40.4, -73.5, 41.0, 4326)$$) ~ 'idx_cities_geom',
  'the && bounding-box operator uses the geometry GiST index'
);
select ok(
  pg_temp.plan_of($$select id from cities where st_dwithin(geom, st_setsrid(st_makepoint(-74.006, 40.7128), 4326), 0.5)$$) ~ 'idx_cities_geom',
  'geometry ST_DWithin uses the GiST index'
);
select ok(
  pg_temp.plan_of($$select id from cities where st_dwithin(geom::geography, st_setsrid(st_makepoint(-74.006, 40.7128), 4326)::geography, 50000)$$) ~ 'idx_cities_geog',
  'geography ST_DWithin uses the GiST expression index'
);
select ok(
  pg_temp.plan_of($$select id from cities order by geom <-> st_setsrid(st_makepoint(-74.0, 40.7), 4326) limit 4$$) ~ 'idx_cities_geom',
  'KNN ordering with <-> uses the GiST index'
);

-- New York and Newark (14 km) are within 50 km of New York; Philadelphia (130 km) is not.
select is(
  (select array_agg(id order by id) from cities
   where st_dwithin(geom::geography, st_setsrid(st_makepoint(-74.006, 40.7128), 4326)::geography, 50000)),
  array[1, 2],
  'geography ST_DWithin 50 km around New York'
);

select is(
  (select array_agg(id order by geom <-> st_setsrid(st_makepoint(-74.0, 40.7), 4326)) from (
    select id, geom from cities order by geom <-> st_setsrid(st_makepoint(-74.0, 40.7), 4326) limit 4
  ) t),
  array[1, 2, 3, 4],
  'nearest four cities by <-> are in order'
);

-- Geodesic distance from New York, rounded to the nearest 10 km.
select is(
  (select array_agg((round(st_distance(c.geom::geography, ny.geom::geography) / 10000) * 10)::int order by c.id)
   from cities c, cities ny where ny.id = 1),
  array[0, 10, 130, 310, 330, 3940],
  'geography ST_Distance from New York (nearest 10 km)'
);

select is(
  (select array_agg(id order by id) from cities
   where st_intersects(geom, st_makeenvelope(-74.5, 40.4, -73.5, 41.0, 4326))),
  array[1, 2],
  'ST_Intersects with ST_MakeEnvelope around New York'
);

-- A 10 km radius circle is about 314 km^2; the polygon approximation is a little smaller.
select ok(
  st_area(st_buffer(st_setsrid(st_makepoint(-74.006, 40.7128), 4326)::geography, 10000)) / 1e6 between 310 and 314,
  'ST_Buffer of 10 km on geography has an area of about 312 km^2'
);

select is(
  (select st_npoints(st_collect(geom)) || ' ' || st_numgeometries(st_collect(geom))
   || ' ' || st_npoints(st_convexhull(st_collect(geom))) from cities),
  '6 6 5',
  'ST_Collect of all cities; the convex hull is a closed ring of 4 vertices'
);

with square as (
  select st_collect(st_makepoint(x, y)) as g
  from (values (0, 0), (10, 0), (10, 10), (0, 10), (5, 5)) as v (x, y)
)
select is(
  (select st_equals(st_convexhull(g), st_makeenvelope(0, 0, 10, 10))::text
   || ' ' || st_area(st_convexhull(g)) || ' ' || st_npoints(st_convexhull(g)) from square),
  'true 100 5',
  'ST_ConvexHull ignores the interior point'
);

-- GEOS: overlay operations on two overlapping 10 x 10 squares.
select is(
  st_area(st_union(st_makeenvelope(0, 0, 10, 10), st_makeenvelope(5, 5, 15, 15)))
  || ' ' || st_area(st_intersection(st_makeenvelope(0, 0, 10, 10), st_makeenvelope(5, 5, 15, 15))),
  '175 25',
  'GEOS ST_Union and ST_Intersection areas'
);

-- PROJ: WGS 84 to web mercator.
select is(
  (select round(st_x(p)::numeric, 1) || ' ' || round(st_y(p)::numeric, 1) || ' ' || st_srid(p)
   from (select st_transform(st_setsrid(st_makepoint(-74, 40), 4326), 3857) as p) t),
  '-8237642.3 4865942.3 3857',
  'PROJ ST_Transform from 4326 to 3857'
);

select * from finish();

rollback;

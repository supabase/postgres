-- ext_earthdistance exercise: great-circle and point distances with rounded results; no tables.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'earthdistance') as need \gset
\if :need
do $$
begin
  create extension if not exists earthdistance schema extensions cascade;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_earthdistance_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

do $$
begin
  -- earthdistance uses a spherical earth of radius 6378168 m: one degree of
  -- longitude on the equator is about 111320 m
  assert round(earth_distance(ll_to_earth(0, 0), ll_to_earth(0, 1)) / 1000) = 111, 'equator degree should be about 111 km, got ' || earth_distance(ll_to_earth(0, 0), ll_to_earth(0, 1));
  assert round(earth_distance(ll_to_earth(40.7128, -74.0060), ll_to_earth(51.5074, -0.1278)) / 1000) = 5576, 'NYC-London should be about 5576 km, got ' || earth_distance(ll_to_earth(40.7128, -74.0060), ll_to_earth(51.5074, -0.1278));
  assert round(('(0,0)'::point <@> '(0,1)'::point)::numeric, 1) = 69.1, 'point <@> in statute miles, got ' || ('(0,0)'::point <@> '(0,1)'::point);
  assert earth_distance(ll_to_earth(10, 20), ll_to_earth(10, 20)) = 0, 'same point has zero distance';
  assert round(latitude(ll_to_earth(12.5, 40))::numeric, 6) = 12.5 and round(longitude(ll_to_earth(12.5, 40))::numeric, 6) = 40, 'latitude()/longitude() invert ll_to_earth';
  -- earth_box is a bounding cube: contains a point 111 km away at 150 km, not at 100 km
  assert earth_box(ll_to_earth(0, 0), 150000) @> ll_to_earth(0, 1), 'earth_box(150 km) contains a point 111 km away';
  assert not (earth_box(ll_to_earth(0, 0), 100000) @> ll_to_earth(0, 1)), 'earth_box(100 km) does not contain a point 111 km away';
  assert earth() = 6378168, 'earth radius constant';
end $$;
rollback;

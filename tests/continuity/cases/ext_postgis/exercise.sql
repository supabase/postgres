-- ext_postgis exercise: self-contained PostGIS functionality on a scratch
-- table; rolled back, so safe to run concurrently. Rounded outputs only.
begin;
select 'tsx_ext_postgis_' || pg_backend_pid() as sch \gset
create schema :"sch";
set local search_path = :"sch", extensions, public;

create table t (id int primary key, g geometry(Geometry, 4326));
insert into t values
  (1, st_geomfromtext('POINT(2 3)', 4326)),
  (2, st_geomfromtext('LINESTRING(0 0,3 4)', 4326)),
  (3, st_geomfromtext('POLYGON((0 0,4 0,4 4,0 4,0 0))', 4326)),
  (4, st_geomfromtext('POLYGON((0 0,2 2,2 0,0 2,0 0))', 4326));   -- bowtie: invalid
create index on t using gist (g);

do $$
declare
  got text;
begin
  assert (select postgis_lib_version() is not null), 'postgis_lib_version';
  assert (select st_length(g) from t where id = 2) = 5, 'line length 3-4-5';
  assert (select st_area(g) from t where id = 3) = 16, 'polygon area';
  assert not st_isvalid((select g from t where id = 4)), 'bowtie is invalid';
  assert st_isvalid(st_makevalid((select g from t where id = 4))), 'st_makevalid repairs it';
  assert round(st_area(st_makevalid((select g from t where id = 4)))::numeric, 6) = 2, 'repaired bowtie keeps both triangles (area 2)';
  assert (select array_agg(id order by id) from t where id < 4 and st_intersects(g, st_geomfromtext('POINT(2 2)', 4326))) = '{3}', 'point in polygon';
  assert (select array_agg(id order by id) from t where id < 4 and st_dwithin(g, st_geomfromtext('POINT(2 3)', 4326), 0.1)) = '{1,3}', 'dwithin';

  -- GEOS-backed constructions
  assert round(st_area(st_buffer(st_geomfromtext('POINT(0 0)'), 1, 32))::numeric, 2) = 3.14, 'buffer area (32 segments per quadrant)';
  assert st_astext(st_centroid(st_geomfromtext('POLYGON((0 0,4 0,4 4,0 4,0 0))'))) = 'POINT(2 2)', 'centroid';
  assert st_astext(st_convexhull(st_geomfromtext('MULTIPOINT(0 0,4 0,2 1,4 4,0 4)'))) = 'POLYGON((0 0,0 4,4 4,4 0,0 0))', 'convex hull';
  assert st_astext(st_union(st_geomfromtext('POLYGON((0 0,1 0,1 1,0 1,0 0))'), st_geomfromtext('POLYGON((1 0,2 0,2 1,1 1,1 0))')))
         = 'POLYGON((0 0,0 1,1 1,2 1,2 0,1 0,0 0))', 'union of adjacent squares';
  assert st_astext(st_difference(st_geomfromtext('LINESTRING(0 0,4 0)'), st_geomfromtext('LINESTRING(1 0,2 0)'))) = 'MULTILINESTRING((0 0,1 0),(2 0,4 0))', 'difference';
  assert st_astext(st_simplify(st_geomfromtext('LINESTRING(0 0,1 0.01,2 0)'), 0.1)) = 'LINESTRING(0 0,2 0)', 'simplify';
  assert st_astext(st_snaptogrid(st_geomfromtext('POINT(1.234 5.678)'), 0.1)) = 'POINT(1.2 5.7)', 'snaptogrid';
  assert (select count(*) from st_dump(st_geomfromtext('MULTIPOINT(0 0,1 1,2 2)'))) = 3, 'st_dump';
  assert st_astext(st_pointonsurface(st_geomfromtext('POLYGON((0 0,4 0,4 4,0 4,0 0))'))) like 'POINT(%', 'pointonsurface';
  assert st_relate(st_geomfromtext('POINT(1 1)'), st_geomfromtext('POLYGON((0 0,4 0,4 4,0 4,0 0))')) = '0FFFFF212', 'DE-9IM relate';

  -- I/O formats
  assert st_astext(st_geomfromgeojson('{"type":"Point","coordinates":[1.5,2.5]}')) = 'POINT(1.5 2.5)', 'geojson in';
  assert st_asgeojson(st_geomfromtext('POINT(1.5 2.5)', 4326), 3) like '%"coordinates":[1.5,2.5]%', 'geojson out';
  assert upper(encode(st_asbinary(st_geomfromtext('POINT(1 2)'), 'NDR'), 'hex')) = '0101000000000000000000F03F0000000000000040', 'wkb out';
  assert st_astext(st_geomfromwkb(decode('0101000000000000000000F03F0000000000000040', 'hex'))) = 'POINT(1 2)', 'wkb in';
  assert st_asewkt(st_geomfromewkb(st_asewkb(st_geomfromewkt('SRID=4326;POINT(1 2)')))) = 'SRID=4326;POINT(1 2)', 'ewkb round trip';
  assert st_asgml(st_geomfromtext('POINT(1 2)', 4326), 0) like '%<gml:coordinates>1,2</gml:coordinates>%', 'gml out';
  assert st_asewkt(st_geomfromgml('<gml:Point srsName="EPSG:4326" xmlns:gml="http://www.opengis.net/gml"><gml:coordinates>1,2</gml:coordinates></gml:Point>')) = 'SRID=4326;POINT(1 2)', 'gml in';
  assert st_geohash(st_geomfromtext('POINT(-5.6 42.6)', 4326), 6) = 'ezs42e', 'geohash';
  assert length(st_asmvtgeom(st_geomfromtext('POINT(1 1)', 3857), st_makeenvelope(0, 0, 4, 4, 3857))::text) > 0, 'asmvtgeom';

  -- PROJ-backed transforms; tolerances, not exact floats
  assert st_astext(st_transform(st_setsrid(st_makepoint(1, 1), 4326), 3857), 1) = 'POINT(111319.5 111325.1)', '4326 to 3857';
  assert st_astext(st_transform(st_setsrid(st_makepoint(500000, 0), 32631), 4326), 4) = 'POINT(3 0)', 'UTM 31N to 4326';
  assert round(st_x(st_transform(st_transform(st_setsrid(st_makepoint(2.35, 48.85), 4326), 2154), 4326))::numeric, 5) = 2.35, 'round trip through Lambert-93 (2154)';
  assert st_x(st_transform(st_setsrid(st_makepoint(2.35, 48.85), 4326), 2154)) between 650000 and 660000, 'Paris easting in Lambert-93';

  -- geography (spheroidal)
  assert abs(st_distance('SRID=4326;POINT(0 0)'::geography, 'SRID=4326;POINT(1 0)'::geography) - 111319.49) < 1, 'geography equatorial degree';
  assert abs(st_length('SRID=4326;LINESTRING(0 0,0 1)'::geography) - 110574.39) < 1, 'geography meridian degree at the equator';
  assert abs(st_distance('SRID=4326;POINT(2.35 48.85)'::geography, 'SRID=4326;POINT(-0.12 51.5)'::geography) / 1000 - 343.9) < 1, 'Paris to London, km';

  -- aggregates and clustering
  assert (select st_astext(st_extent(g)::geometry) from t where id in (2, 3)) = 'POLYGON((0 0,0 4,4 4,4 0,0 0))', 'st_extent';
  assert (select st_npoints(st_collect(g)) from t where id < 3) = 3, 'collect/npoints';

  -- gist index equals seq scan
  set local enable_seqscan = off;
  select string_agg(id::text, ',' order by id) into got from t where g && st_makeenvelope(1, 1, 3, 3, 4326);
  assert got = '1,2,3,4', 'gist bbox got ' || got;
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select string_agg(id::text, ',' order by id) into got from t where g && st_makeenvelope(1, 1, 3, 3, 4326);
  assert got = '1,2,3,4', 'seq bbox got ' || got;

  -- invalid geometry text is a parse error
  begin
    perform 'x'::geometry;
    assert false, 'invalid geometry text must error';
  exception when others then
    assert sqlstate <> 'P0004', 'expected a parse error, got ' || sqlerrm;
  end;
end $$;
rollback;

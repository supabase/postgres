-- ext_postgis verify: read-only. Typmod metadata (geometry_columns /
-- geography_columns), stored values, spatial predicates, index scans vs seq
-- scans on all three index methods, and the spatial_ref_sys rows in use.
-- Floats are rounded or compared with tolerances.
begin transaction read only;
set local search_path = ts_ext_postgis, extensions, public;

do $$
declare
  got text;
  idx int[];
  seq int[];
  box geometry := st_makeenvelope(-3.5, 42.5, 2.5, 46.5, 4326);
  pt  geometry := st_setsrid(st_makepoint(0.1, 45.3), 4326);
begin
  assert (select count(*) from ts_ext_postgis.pts) = 400, 'pts has 400 rows';
  assert (select count(*) from ts_ext_postgis.pts_spgist) = 400, 'pts_spgist has 400 rows';
  assert (select count(*) from ts_ext_postgis.pts_brin) = 400, 'pts_brin has 400 rows';
  assert (select count(*) from ts_ext_postgis.zones) = 4, 'zones has 4 rows';

  -- typmod metadata as reported by the views
  select string_agg(f_table_name || '.' || f_geometry_column || ':' || upper(type) || ':' || srid || ':' || coord_dimension,
                    ' ' order by f_table_name, f_geometry_column) into got
    from geometry_columns where f_table_schema = 'ts_ext_postgis';
  assert got = 'pts.geom:POINT:4326:2 pts_brin.geom:POINT:4326:2 pts_spgist.geom:POINT:4326:2 '
               'zones.area:POLYGON:4326:2 zones.mixed:GEOMETRY:0:2 zones.route:LINESTRING:32631:3',
         'geometry_columns, got ' || coalesce(got, 'null');
  select f_table_name || '.' || f_geography_column || ':' || upper(type) || ':' || srid || ':' || coord_dimension into got
    from geography_columns where f_table_schema = 'ts_ext_postgis';
  assert got = 'pts.geog:POINT:4326:2', 'geography_columns, got ' || coalesce(got, 'null');

  -- stored values round trip
  assert (select st_astext(geom) from ts_ext_postgis.pts where id = 110) = 'POINT(0 45)', 'pts id 110 is POINT(0 45)';
  assert (select st_astext(geom) from ts_ext_postgis.pts where id = 399) = 'POINT(9 59)', 'pts id 399 is POINT(9 59)';
  assert (select st_srid(geom) from ts_ext_postgis.pts where id = 0) = 4326, 'point srid';
  assert (select st_astext(geog) from ts_ext_postgis.pts where id = 110) = 'POINT(0 45)', 'geography value';
  assert (select st_astext(st_force2d(route)) || ' ' || st_zmin(route) || ' ' || st_zmax(route) || ' ' || st_ndims(route) || ' ' || st_srid(route)
            from ts_ext_postgis.zones where id = 1) = 'LINESTRING(500000 5000000,500100 5000000,500100 5000100) 10 30 3 32631', 'route value with Z';
  assert (select st_srid(mixed) from ts_ext_postgis.zones where id = 2) = 3857, 'unconstrained column keeps its own srid';
  assert (select round(st_area(area)::numeric, 6) from ts_ext_postgis.zones where id = 4) = 1.000000, 'z4 planar area';
  assert (select round(st_length(route)::numeric, 3) from ts_ext_postgis.zones where id = 1) = 200.000, 'route planar length';

  -- predicates and measures
  assert (select array_agg(id order by id) from ts_ext_postgis.zones z
           where st_intersects(z.area, st_geomfromtext('POINT(0.75 45.75)', 4326))) = '{1,4}', 'zones containing (0.75,45.75)';
  assert (select array_agg(a.id || '-' || b.id order by a.id, b.id) from ts_ext_postgis.zones a join ts_ext_postgis.zones b on a.id < b.id
           where st_overlaps(a.area, b.area)) = '{1-4,2-4}', 'overlapping zones';
  assert (select array_agg(a.id || '-' || b.id order by a.id, b.id) from ts_ext_postgis.zones a join ts_ext_postgis.zones b on a.id < b.id
           where st_touches(a.area, b.area)) = '{1-2}', 'touching zones';
  assert (select round(st_area(st_intersection(a.area, b.area))::numeric, 6) from ts_ext_postgis.zones a, ts_ext_postgis.zones b
           where a.id = 1 and b.id = 4) = 0.25, 'intersection area';
  assert (select st_astext(st_envelope(st_union(area))) from ts_ext_postgis.zones where id in (1, 2))
         = 'POLYGON((0 45,0 46,2 46,2 45,0 45))', 'envelope of union';
  -- geography: 1 deg x 1 deg at the equator is ~12309 km^2 (spheroid); 5 grid points within 120 km of (0,45)
  assert (select count(*) from ts_ext_postgis.pts where st_dwithin(geog, st_setsrid(st_makepoint(0, 45), 4326)::geography, 120000)) = 5,
         'geography st_dwithin count';
  assert abs(st_area(st_geomfromtext('POLYGON((0 0,1 0,1 1,0 1,0 0))', 4326)::geography) / 1e6 - 12309) < 5, 'geography area';
  assert abs(st_distance(st_setsrid(st_makepoint(0, 45), 4326)::geography, st_setsrid(st_makepoint(0, 46), 4326)::geography) - 111200) < 100,
         'geography distance of one degree of latitude';

  -- spatial_ref_sys rows for the SRIDs in use
  assert (select count(*) from spatial_ref_sys where srid in (3857, 4326, 32631)) = 3, 'spatial_ref_sys has 3857, 4326, 32631';
  assert (select srtext like 'GEOGCS["WGS 84"%' and proj4text like '%+proj=longlat%' from spatial_ref_sys where srid = 4326),
         'srid 4326 definition';
  assert (select auth_name || ':' || auth_srid from spatial_ref_sys where srid = 32631) = 'EPSG:32631', 'srid 32631 authority';
  assert (select st_astext(st_transform(st_setsrid(st_makepoint(1, 1), 4326), 3857), 1)) = 'POINT(111319.5 111325.1)', 'transform 4326 to 3857';
  assert (select st_astext(st_transform(st_setsrid(st_makepoint(3, 0), 4326), 32631), 0)) = 'POINT(500000 0)',
         'transform to UTM 31N on its central meridian';

  -- index scans must equal seq scans, per index method: bbox and KNN
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by id) into idx from ts_ext_postgis.pts where geom && box;
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by id) into seq from ts_ext_postgis.pts where geom && box;
  assert idx = seq, format('gist bbox %s equals seq %s', idx, seq);
  assert cardinality(seq) = 24, 'bbox holds 24 grid points, got ' || cardinality(seq);

  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by id) into idx from ts_ext_postgis.pts_spgist where geom && box;
  select array_agg(id order by id) into seq from ts_ext_postgis.pts_brin where geom && box;
  assert idx = seq and cardinality(idx) = 24, format('spgist %s and brin %s bbox both 24 and equal', idx, seq);
  select array_agg(id order by id) into idx from ts_ext_postgis.pts_spgist where st_contains(box, geom);
  assert cardinality(idx) = 24, 'spgist st_contains count, got ' || cardinality(idx);

  select array_agg(id order by d, id) into idx from (select id, geom <-> pt as d from ts_ext_postgis.pts order by geom <-> pt limit 3) s;
  select array_agg(id order by d, id) into seq from (select id, geom <-> pt as d from ts_ext_postgis.pts_spgist order by geom <-> pt limit 3) s;
  assert idx = '{110,130,111}', 'gist knn, got ' || idx::text;
  assert seq = '{110,130,111}', 'spgist knn, got ' || seq::text;
  select array_agg(id order by d, id) into idx
    from (select id, geog <-> st_setsrid(st_makepoint(0.3, 45), 4326)::geography as d from ts_ext_postgis.pts
           order by geog <-> st_setsrid(st_makepoint(0.3, 45), 4326)::geography limit 3) s;
  assert idx = '{110,111,109}', 'geography gist knn, got ' || idx::text;

  -- indexes exist with the right access methods
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am m on m.oid = c.relam
           where i.indisvalid and i.indisready and c.relnamespace = 'ts_ext_postgis'::regnamespace
             and ((c.relname in ('pts_geom_gist', 'pts_geog_gist', 'zones_area_gist') and m.amname = 'gist')
               or (c.relname = 'pts_spgist_idx' and m.amname = 'spgist')
               or (c.relname = 'pts_brin_idx' and m.amname = 'brin'))) = 5, 'five valid spatial indexes with the right methods';
end $$;

commit;

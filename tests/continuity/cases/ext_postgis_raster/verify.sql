-- ext_postgis_raster verify: read-only. raster_columns metadata (from the
-- constraints), pixel values by pixel and by world coordinate, band
-- statistics, and index vs seq scan equality on tile footprints.
begin transaction read only;
set local search_path = ts_ext_postgis_raster, extensions, public;

do $$
declare
  idx int[];
  seq int[];
begin
  assert (select count(*) from ts_ext_postgis_raster.tiles) = 2, 'two tiles';

  assert (select srid || ':' || scale_x || ':' || scale_y || ':' || blocksize_x || ':' || blocksize_y || ':' || num_bands || ':' || out_db::text
            from raster_columns where r_table_schema = 'ts_ext_postgis_raster' and r_table_name = 'tiles' and r_raster_column = 'rast')
         = '4326:1:-1:10:10:1:{f}', 'raster_columns metadata, got '
           || coalesce((select srid || ':' || scale_x || ':' || scale_y || ':' || blocksize_x || ':' || blocksize_y || ':' || num_bands || ':' || out_db::text
                          from raster_columns where r_table_schema = 'ts_ext_postgis_raster'), 'no row');

  -- structure
  assert (select st_width(rast) || 'x' || st_height(rast) || ' bands=' || st_numbands(rast) || ' srid=' || st_srid(rast) || ' type=' || st_bandpixeltype(rast, 1)
            from ts_ext_postgis_raster.tiles where id = 1) = '10x10 bands=1 srid=4326 type=8BUI', 'raster structure';
  assert (select st_astext(st_convexhull(rast)) from ts_ext_postgis_raster.tiles where id = 2) = 'POLYGON((10 10,20 10,20 0,10 0,10 10))', 'tile b footprint';
  assert (select st_upperleftx(rast) || ',' || st_upperlefty(rast) || ',' || st_scalex(rast) || ',' || st_scaley(rast)
            from ts_ext_postgis_raster.tiles where id = 1) = '0,10,1,-1', 'geotransform';
  assert (select st_bandnodatavalue(rast, 1) from ts_ext_postgis_raster.tiles where id = 1) = 0, 'nodata value 0';

  -- pixel values
  assert (select st_value(rast, 1, 3, 4) from ts_ext_postgis_raster.tiles where id = 1) = 200, 'tile a pixel (3,4)';
  assert (select st_value(rast, 1, 1, 1) from ts_ext_postgis_raster.tiles where id = 1) = 5, 'tile a pixel (1,1)';
  assert (select st_value(rast, 1, 1, 1) from ts_ext_postgis_raster.tiles where id = 2) = 1, 'tile b pixel (1,1)';
  assert (select st_value(rast, 1, 10, 10) from ts_ext_postgis_raster.tiles where id = 2) = 7, 'tile b pixel (10,10)';
  -- pixel (3,4) of tile a covers lon 2..3, lat 6..7
  assert (select st_value(rast, 1, st_setsrid(st_makepoint(2.5, 6.5), 4326)) from ts_ext_postgis_raster.tiles where id = 1) = 200, 'value at world coordinate';
  assert (select st_value(rast, 1, st_setsrid(st_makepoint(2.5, 6.5), 4326)) from ts_ext_postgis_raster.tiles where id = 2) is null, 'outside tile b';
  assert (select st_worldtorastercoordx(rast, 2.5, 6.5) || ',' || st_worldtorastercoordy(rast, 2.5, 6.5) from ts_ext_postgis_raster.tiles where id = 1) = '3,4', 'world to raster coord';

  -- statistics
  assert (select (st_summarystats(rast, 1)).count || ':' || (st_summarystats(rast, 1)).sum || ':' || (st_summarystats(rast, 1)).min || ':' || (st_summarystats(rast, 1)).max
            from ts_ext_postgis_raster.tiles where id = 1) = '100:695:5:200', 'summary stats tile a';  -- 99 * 5 + 200
  assert (select (st_summarystats(rast, 1)).sum from ts_ext_postgis_raster.tiles where id = 2) = 694, 'tile b sum 99 * 7 + 1';
  assert (select string_agg(value || '=' || count, ',' order by value) from st_valuecount((select rast from ts_ext_postgis_raster.tiles where id = 1), 1)) = '5=99,200=1', 'valuecount of tile a';

  -- footprint index vs seq scan
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by id) into idx from ts_ext_postgis_raster.tiles where st_convexhull(rast) && st_makeenvelope(9, 4, 11, 6, 4326);
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by id) into seq from ts_ext_postgis_raster.tiles where st_convexhull(rast) && st_makeenvelope(9, 4, 11, 6, 4326);
  assert idx = '{1,2}' and seq = idx, format('footprint overlap idx %s seq %s', idx, seq);
  assert (select array_agg(id order by id) from ts_ext_postgis_raster.tiles where st_intersects(rast, st_setsrid(st_makepoint(15, 5), 4326))) = '{2}', 'st_intersects with a point';
end $$;

commit;

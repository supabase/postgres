-- ext_postgis_raster exercise: raster algebra and conversions on scratch
-- rasters; rolled back, safe to run concurrently. Output formats that need
-- GDAL drivers (ST_AsPNG, ST_AsGDALRaster) are deliberately not used:
-- postgis.gdal_enabled_drivers is DISABLE_ALL on these images.
begin;
set local search_path = extensions, public;
do $$
declare
  r raster;
  r2 raster;
begin
  assert postgis_raster_lib_version() is not null, 'postgis_raster_lib_version';
  r := st_addband(st_makeemptyraster(4, 4, 0, 4, 1, -1, 0, 0, 4326), 1, '32BF'::text, 2.5, -9999);
  r := st_setvalue(r, 1, 2, 2, 10.5);
  assert st_value(r, 1, 1, 1) = 2.5 and st_value(r, 1, 2, 2) = 10.5, '32BF values';
  assert st_bandpixeltype(r, 1) = '32BF', 'pixel type';

  -- map algebra
  r2 := st_mapalgebra(r, 1, '32BF'::text, '[rast] * 2');
  assert st_value(r2, 1, 1, 1) = 5 and st_value(r2, 1, 2, 2) = 21, 'map algebra [rast] * 2';
  r2 := st_mapalgebra(r, 1, r, 1, '[rast1] + [rast2]');
  assert st_value(r2, 1, 2, 2) = 21, 'two-raster map algebra';

  -- reclass and band statistics
  r2 := st_reclass(r, 1, '0-5:1, 5-20:2', '8BUI');
  assert st_value(r2, 1, 1, 1) = 1 and st_value(r2, 1, 2, 2) = 2, 'reclass';
  assert (select round((st_summarystats(r, 1)).mean::numeric, 4) = 3.0000), 'mean (15 * 2.5 + 10.5) / 16';
  assert (select string_agg(count::text, ',' order by min) from st_histogram(r, 1, 2, false)) = '15,1', 'histogram: 15 low pixels, 1 high';

  -- geometry to raster, raster to polygons
  r2 := st_asraster(st_geomfromtext('POLYGON((0 0,2 0,2 2,0 2,0 0))', 4326), 1.0, 1.0, '8BUI'::text, 1, 0);
  assert st_width(r2) = 2 and st_height(r2) = 2 and st_value(r2, 1, 1, 1) = 1, 'st_asraster';
  assert (select count(*) from st_dumpaspolygons(r2)) >= 1, 'dumpaspolygons';
  assert (select round(sum(st_area(geom))::numeric, 6) from st_dumpaspolygons(r2)) = 4, 'polygonized area';
  assert st_value(st_clip(r, st_geomfromtext('POLYGON((0 2,2 2,2 4,0 4,0 2))', 4326)), 1, 1, 1) = 2.5, 'clip keeps pixel values inside';
  assert st_value(st_clip(r, st_geomfromtext('POLYGON((0 2,2 2,2 4,0 4,0 2))', 4326)), 1, 4, 4) is null, 'clip nodata outside';

  -- tiling and band handling
  assert (select count(*) from st_tile(r, 2, 2)) = 4, 'st_tile 4x4 into 2x2 tiles';
  assert st_numbands(st_addband(r, '8BUI'::text, 1, 0)) = 2, 'add band';
  assert st_equals(st_envelope(r), st_makeenvelope(0, 0, 4, 4, 4326)), 'envelope';
  assert st_isempty(st_makeemptyraster(0, 0, 0, 0, 1, -1, 0, 0, 4326)), 'empty raster';
  assert st_srid(st_transform(r, 3857)) = 3857, 'raster transform (PROJ/GDAL warp)';
  assert st_scalex(st_transform(r, 3857)) between 100000 and 120000, 'transformed pixel size is about one degree in meters';
end $$;
rollback;

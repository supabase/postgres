-- ext_postgis_raster populate: two adjacent 10x10 one-band 8BUI tiles in
-- SRID 4326 (pixel size 1 x -1, tile a covers lon 0..10, tile b 10..20, both
-- lat 0..10). Tile a is filled with 5 and has pixel (3,4) = 200; tile b is
-- filled with 7 and has pixel (1,1) = 1. Rows only: the raster constraints
-- (which raster_columns reports) are created by setup.sql.
set search_path = ts_ext_postgis_raster, extensions, public;

insert into ts_ext_postgis_raster.tiles (id, name, rast) values
  (1, 'a', st_setvalue(st_addband(st_makeemptyraster(10, 10, 0, 10, 1, -1, 0, 0, 4326), 1, '8BUI'::text, 5, 0), 1, 3, 4, 200)),
  (2, 'b', st_setvalue(st_addband(st_makeemptyraster(10, 10, 10, 10, 1, -1, 0, 0, 4326), 1, '8BUI'::text, 7, 0), 1, 1, 1, 1));

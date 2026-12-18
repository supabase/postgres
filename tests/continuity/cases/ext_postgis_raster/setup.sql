-- ext_postgis_raster setup: postgis_raster (needs postgis; both in `extensions`)
-- and a table of raster tiles with the usual GiST index on the tile footprint.
-- No rows. The raster constraints are written out explicitly, the same set
-- addrasterconstraints() infers from loaded data (that function is DDL and needs
-- rows, so it cannot run here or in populate): SRID 4326, pixel size 1 x -1,
-- 10x10 blocks, one 8BUI band with nodata 0, in-db, aligned to the grid, and a
-- (NOT VALID, as that function does) maximum extent of lon 0..20, lat 0..10.
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists postgis_raster with schema extensions;

set search_path = ts_ext_postgis_raster, extensions, public;

create schema ts_ext_postgis_raster;

create table ts_ext_postgis_raster.tiles (
  id   int primary key,
  name text not null,
  rast raster not null
);
create index tiles_hull_gist on ts_ext_postgis_raster.tiles using gist (st_convexhull(rast));

alter table ts_ext_postgis_raster.tiles
  add constraint enforce_srid_rast check (st_srid(rast) = 4326),
  add constraint enforce_out_db_rast check (_raster_constraint_out_db(rast) = '{f}'::boolean[]),
  add constraint enforce_scalex_rast check (round(st_scalex(rast)::numeric, 10) = round(1::numeric, 10)),
  add constraint enforce_scaley_rast check (round(st_scaley(rast)::numeric, 10) = round(-1::numeric, 10)),
  add constraint enforce_width_rast check (st_width(rast) = 10),
  add constraint enforce_height_rast check (st_height(rast) = 10),
  add constraint enforce_same_alignment_rast check (st_samealignment(rast, '0100000000000000000000F03F000000000000F0BF0000000000000000000000000000244000000000000000000000000000000000E610000001000100'::raster)),
  add constraint enforce_num_bands_rast check (st_numbands(rast) = 1),
  add constraint enforce_pixel_types_rast check (_raster_constraint_pixel_types(rast) = '{8BUI}'::text[]),
  add constraint enforce_nodata_values_rast check (_raster_constraint_nodata_values(rast) = '{0.0000000000}'::numeric[]),
  add constraint enforce_max_extent_rast check (st_envelope(rast) @ '0103000020E610000001000000050000000000000000000000000000000000000000000000000000000000000000002440000000000000344000000000000024400000000000003440000000000000000000000000000000000000000000000000'::geometry) not valid;

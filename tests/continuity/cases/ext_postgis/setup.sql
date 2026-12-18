-- ext_postgis setup: PostGIS in the `extensions` schema (Supabase convention;
-- the version is chosen by the driver) and tables covering the spatial column
-- kinds a customer has: typmod-constrained geometry (2D, 3D, non-WGS84 SRID),
-- geography, and one table per index method (GiST, SP-GiST, BRIN). No rows.
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;

set search_path = ts_ext_postgis, extensions, public;

create schema ts_ext_postgis;

create table ts_ext_postgis.pts (
  id   int primary key,
  geom geometry(Point, 4326) not null,
  geog geography(Point, 4326) not null
);
create index pts_geom_gist on ts_ext_postgis.pts using gist (geom);
create index pts_geog_gist on ts_ext_postgis.pts using gist (geog);

create table ts_ext_postgis.pts_spgist (id int primary key, geom geometry(Point, 4326) not null);
create index pts_spgist_idx on ts_ext_postgis.pts_spgist using spgist (geom);

create table ts_ext_postgis.pts_brin (id int primary key, geom geometry(Point, 4326) not null);
create index pts_brin_idx on ts_ext_postgis.pts_brin using brin (geom);

create table ts_ext_postgis.zones (
  id    int primary key,
  name  text not null,
  area  geometry(Polygon, 4326) not null,
  route geometry(LineStringZ, 32631),
  mixed geometry                       -- unconstrained
);
create index zones_area_gist on ts_ext_postgis.zones using gist (area);

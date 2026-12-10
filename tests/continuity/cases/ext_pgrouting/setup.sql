-- ext_pgrouting setup: pgrouting (needs postgis; both in `extensions`) and a
-- road-network edge table with the columns pgRouting expects, a geometry per
-- edge and a GiST index on it. No rows.
create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists pgrouting with schema extensions;

set search_path = ts_ext_pgrouting, extensions, public;

create schema ts_ext_pgrouting;

create table ts_ext_pgrouting.edges (
  id           int primary key,
  source       int not null,
  target       int not null,
  cost         float8 not null,
  reverse_cost float8 not null,        -- negative: not traversable backwards
  geom         geometry(LineString, 4326) not null
);
create index edges_geom_gist on ts_ext_pgrouting.edges using gist (geom);

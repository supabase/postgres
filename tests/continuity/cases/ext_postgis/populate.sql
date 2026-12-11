-- ext_postgis populate: a 20 x 20 grid of points at integer lon/lat
-- (id i = 0..399 sits at lon -10 + i % 20, lat 40 + i / 20), copied into all
-- three index-method tables, plus four named zones.
set search_path = ts_ext_postgis, extensions, public;

insert into ts_ext_postgis.pts (id, geom, geog)
select i, g, g::geography
  from (select i, st_setsrid(st_makepoint(-10 + i % 20, 40 + i / 20), 4326) as g
          from generate_series(0, 399) as s (i)) q;
insert into ts_ext_postgis.pts_spgist select id, geom from ts_ext_postgis.pts;
insert into ts_ext_postgis.pts_brin select id, geom from ts_ext_postgis.pts;

-- unit squares: z1 at (0,45)-(1,46), z2 at (1,45)-(2,46), z3 far away, z4 overlaps z1
insert into ts_ext_postgis.zones (id, name, area, route, mixed) values
  (1, 'z1', st_geomfromtext('POLYGON((0 45,1 45,1 46,0 46,0 45))', 4326),
            st_geomfromewkt('SRID=32631;LINESTRING Z (500000 5000000 10, 500100 5000000 20, 500100 5000100 30)'),
            st_geomfromtext('POINT(1 2)', 4326)),
  (2, 'z2', st_geomfromtext('POLYGON((1 45,2 45,2 46,1 46,1 45))', 4326), null,
            st_geomfromtext('LINESTRING(0 0,1 1)', 3857)),
  (3, 'z3', st_geomfromtext('POLYGON((-8 41,-7 41,-7 42,-8 42,-8 41))', 4326), null, null),
  (4, 'z4', st_geomfromtext('POLYGON((0.5 45.5,1.5 45.5,1.5 46.5,0.5 46.5,0.5 45.5))', 4326), null, null);

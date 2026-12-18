-- ext_postgis touch: writes through the populated tables and their indexes,
-- including typmod enforcement; rolled back so verify.sql still passes.
begin;
set local search_path = ts_ext_postgis, extensions, public;
do $$
declare
  got int[];
  msg text;
begin
  -- a new point is found through each index method
  insert into ts_ext_postgis.pts (id, geom, geog) values (1000, st_setsrid(st_makepoint(0.1, 45.1), 4326), st_setsrid(st_makepoint(0.1, 45.1), 4326)::geography);
  insert into ts_ext_postgis.pts_spgist values (1000, st_setsrid(st_makepoint(0.1, 45.1), 4326));
  insert into ts_ext_postgis.pts_brin values (1000, st_setsrid(st_makepoint(0.1, 45.1), 4326));
  set local enable_seqscan = off;
  select array_agg(id order by id) into got from ts_ext_postgis.pts where geom && st_makeenvelope(0.05, 45.05, 0.15, 45.15, 4326);
  assert got = '{1000}', 'gist finds the new point, got ' || got::text;
  select array_agg(id order by id) into got from ts_ext_postgis.pts_spgist where geom && st_makeenvelope(0.05, 45.05, 0.15, 45.15, 4326);
  assert got = '{1000}', 'spgist finds the new point, got ' || got::text;
  select array_agg(id order by id) into got from ts_ext_postgis.pts_brin where geom && st_makeenvelope(0.05, 45.05, 0.15, 45.15, 4326);
  assert got = '{1000}', 'brin finds the new point, got ' || got::text;
  select array_agg(id) into got from (select id from ts_ext_postgis.pts order by geog <-> st_setsrid(st_makepoint(0.1, 45.1), 4326)::geography limit 1) s;
  assert got = '{1000}', 'geography knn finds the new point, got ' || got::text;

  -- update moves it out of the old box and into a new one
  update ts_ext_postgis.pts set geom = st_setsrid(st_makepoint(5.5, 50.5), 4326) where id = 1000;
  select array_agg(id order by id) into got from ts_ext_postgis.pts where geom && st_makeenvelope(0.05, 45.05, 0.15, 45.15, 4326);
  assert got is null, 'old box is empty after the update, got ' || got::text;
  select array_agg(id order by id) into got from ts_ext_postgis.pts where geom && st_makeenvelope(5.4, 50.4, 5.6, 50.6, 4326);
  assert got = '{1000}', 'new box finds the moved point, got ' || got::text;
  delete from ts_ext_postgis.pts where id = 1000;
  assert (select count(*) from ts_ext_postgis.pts) = 400, 'delete restores the row count';

  -- typmod constraints still enforced
  begin
    insert into ts_ext_postgis.pts (id, geom, geog) values (1001, st_setsrid(st_makepoint(1, 1), 3857), st_setsrid(st_makepoint(1, 1), 4326)::geography);
    assert false, 'wrong SRID must be rejected';
  exception when others then
    get stacked diagnostics msg = message_text;
    assert msg like '%SRID (3857) does not match column SRID (4326)%', 'srid mismatch message, got ' || msg;
  end;
  begin
    insert into ts_ext_postgis.pts (id, geom, geog) values (1002, st_setsrid(st_makeline(st_makepoint(0, 0), st_makepoint(1, 1)), 4326), st_setsrid(st_makepoint(1, 1), 4326)::geography);
    assert false, 'wrong geometry type must be rejected';
  exception when others then
    get stacked diagnostics msg = message_text;
    assert msg like '%Geometry type (LineString) does not match column type (Point)%', 'type mismatch message, got ' || msg;
  end;
  begin
    insert into ts_ext_postgis.zones (id, name, area, route) values (9, 'bad', st_geomfromtext('POLYGON((0 0,1 0,1 1,0 0))', 4326), st_geomfromtext('LINESTRING(0 0,1 1)', 32631));
    assert false, 'a 2D line must be rejected by a LineStringZ column';
  exception when others then
    get stacked diagnostics msg = message_text;
    assert msg like '%Geometry has Z dimension but column does not%' or msg like '%Column has Z dimension but geometry does not%',
           'dimension mismatch message, got ' || msg;
  end;

  -- change a zone's geometry; the gist index follows
  update ts_ext_postgis.zones set area = st_geomfromtext('POLYGON((20 20,21 20,21 21,20 21,20 20))', 4326) where id = 3;
  select array_agg(id order by id) into got from ts_ext_postgis.zones where area && st_makeenvelope(19, 19, 22, 22, 4326);
  assert got = '{3}', 'moved zone found, got ' || got::text;
end $$;
rollback;

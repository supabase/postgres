-- ext_postgis_raster touch: write through the populated table, including the
-- raster constraints; rolled back so verify.sql still passes.
begin;
set local search_path = ts_ext_postgis_raster, extensions, public;
do $$
declare
  msg text;
begin
  update ts_ext_postgis_raster.tiles set rast = st_setvalue(rast, 1, 10, 10, 99) where id = 1;
  assert (select st_value(rast, 1, 10, 10) from ts_ext_postgis_raster.tiles where id = 1) = 99, 'pixel updated';
  assert (select (st_summarystats(rast, 1)).max from ts_ext_postgis_raster.tiles where id = 1) = 200, 'stats see the update';

  insert into ts_ext_postgis_raster.tiles values (3, 'c', st_addband(st_makeemptyraster(10, 10, 5, 10, 1, -1, 0, 0, 4326), 1, '8BUI'::text, 9, 0));  -- overlaps a and b, inside the max extent
  set local enable_seqscan = off;
  assert (select array_agg(id order by id) from ts_ext_postgis_raster.tiles where st_convexhull(rast) && st_makeenvelope(11, 4, 12, 6, 4326)) = '{2,3}',
         'new tile found through the footprint index';

  -- the registered constraints still reject a differently-shaped raster
  begin
    insert into ts_ext_postgis_raster.tiles values (4, 'bad', st_addband(st_makeemptyraster(5, 5, 30, 10, 1, -1, 0, 0, 4326), 1, '8BUI'::text, 1, 0));
    assert false, 'a 5x5 tile must violate the blocksize constraint';
  exception when check_violation then
    get stacked diagnostics msg = message_text;
    assert msg like '%violates check constraint%', 'constraint message, got ' || msg;
  end;
  begin
    insert into ts_ext_postgis_raster.tiles values (6, 'far', st_addband(st_makeemptyraster(10, 10, 20, 10, 1, -1, 0, 0, 4326), 1, '8BUI'::text, 1, 0));
    assert false, 'a tile outside the registered maximum extent must be rejected';
  exception when check_violation then
    get stacked diagnostics msg = message_text;
    assert msg like '%enforce_max_extent_rast%', 'max extent constraint message, got ' || msg;
  end;
  begin
    insert into ts_ext_postgis_raster.tiles values (5, 'bad', st_addband(st_makeemptyraster(10, 10, 30, 10, 1, -1, 0, 0, 3857), 1, '8BUI'::text, 1, 0));
    assert false, 'a 3857 tile must violate the srid constraint';
  exception when check_violation then null;
  end;
  delete from ts_ext_postgis_raster.tiles where id = 3;
end $$;
rollback;

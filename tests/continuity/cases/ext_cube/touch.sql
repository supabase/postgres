-- ext_cube touch: writes through the table and GiST index, then rolls back.
begin;
set local search_path = ts_ext_cube, extensions, public;
set local enable_seqscan = off;
do $$
begin
  insert into ts_ext_cube.pts (id, c) values (1000, '(50,50)');
  assert (select array_agg(id) from ts_ext_cube.pts where c && '(49,49),(51,51)'::cube) = '{1000}', 'GiST finds inserted cube';
  assert (select id from ts_ext_cube.pts order by c <-> '(49,49)'::cube limit 1) = 1000, 'kNN finds inserted cube';
  update ts_ext_cube.pts set c = '(0.5,0.5)' where id = 1000;
  assert (select count(*) from ts_ext_cube.pts where c && '(49,49),(51,51)'::cube) = 0, 'old position gone';
  assert (select id from ts_ext_cube.pts where c <@ '(0.4,0.4),(0.6,0.6)'::cube) = 1000, 'updated position found';
  delete from ts_ext_cube.pts where id = 1000;
  assert (select count(*) from ts_ext_cube.pts) = 100, 'back to 100 rows';
end $$;
rollback;

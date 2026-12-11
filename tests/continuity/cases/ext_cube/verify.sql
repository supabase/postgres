-- ext_cube verify: read-only; cube operators with literal answers, and the
-- GiST index agrees with a seq scan (including kNN ordering).
begin transaction read only;
set local search_path = ts_ext_cube, extensions, public;

do $$
declare
  q record;
  qry text;
  got int[];
  want int[];
begin
  assert (select count(*) from ts_ext_cube.pts) = 100, 'pts has 100 rows';
  assert (select c::text from ts_ext_cube.pts where id = 35) = '(3, 4)', 'cube text for id 35';
  assert cube_dim('(1,2,3)'::cube) = 3, 'cube_dim';
  assert cube_ll_coord('(1,2),(3,4)'::cube, 2) = 2 and cube_ur_coord('(1,2),(3,4)'::cube, 2) = 4, 'll/ur coords';
  assert round(cube_distance('(0,0)'::cube, '(3,4)'::cube)::numeric, 6) = 5.000000, 'cube_distance 3-4-5';
  assert cube_contains('(0,0),(4,4)'::cube, '(1,1),(2,2)'::cube), 'cube_contains';
  assert cube_overlap('(0,0),(2,2)'::cube, '(1,1),(3,3)'::cube), 'cube_overlap';
  assert cube_union('(0,0)'::cube, '(2,3)'::cube)::text = '(0, 0),(2, 3)', 'cube_union';
  assert cube_inter('(0,0),(2,2)'::cube, '(1,1),(3,3)'::cube)::text = '(1, 1),(2, 2)', 'cube_inter';
  assert round(cube_size('(0,0),(2,3)'::cube)::numeric, 6) = 6.000000, 'cube_size';

  for q in select * from (values
      ('c <@ ''(2,2),(4,4)''::cube', 9),
      ('c && ''(8,8),(20,20)''::cube', 4),
      ('c @> ''(5,5)''::cube', 1),
      ('c = ''(7,7)''::cube', 1),
      ('c <@ cube(array[5,5]::float8[], array[6,9]::float8[])', 10),
      ('cube_distance(c, ''(4.5,4.5)''::cube) < 1', 4)
    ) as t (pred, expected) loop
    qry := format('select array_agg(id order by id) from ts_ext_cube.pts where %s', q.pred);
    set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
    execute qry into got;
    set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
    execute qry into want;
    assert got is not distinct from want, format('%s: index %s vs seq scan %s', q.pred, got, want);
    assert coalesce(cardinality(want), 0) = q.expected, format('%s: %s rows, expected %s', q.pred, coalesce(cardinality(want), 0), q.expected);
  end loop;

  -- kNN: (5,5) is id 56; the four neighbours at distance 1 follow, ties broken by id
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
  select array_agg(id order by d, id) into got
    from (select id, c <-> '(5,5)'::cube as d from ts_ext_cube.pts order by 2 limit 5) s;
  assert got = '{56,46,55,57,66}', format('kNN via index was %s, expected {56,46,55,57,66}', got);
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by d, id) into want
    from (select id, c <-> '(5,5)'::cube as d from ts_ext_cube.pts order by 2 limit 5) s;
  assert got = want, format('kNN index %s vs seq scan %s', got, want);
end $$;

commit;

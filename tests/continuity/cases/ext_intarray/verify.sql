-- ext_intarray verify: read-only; intarray functions/operators with literal
-- answers, and GiST and GIN indexes agree with a seq scan. Expected counts
-- were derived with plain-SQL arithmetic (e.g. count of i with i%10 = 9).
begin transaction read only;
set local search_path = ts_ext_intarray, extensions, public;

do $$
declare
  q record;
  col text;
  qry text;
  got int[];
  want int[];
begin
  assert (select count(*) from ts_ext_intarray.arrs) = 100, 'arrs has 100 rows';
  assert (select g from ts_ext_intarray.arrs where id = 59) = '{9,3,2}', 'array for id 59';
  assert sort('{3,1,2,2}'::int[]) = '{1,2,2,3}', 'sort';
  assert uniq(sort('{3,1,2,2}'::int[])) = '{1,2,3}', 'uniq';
  assert sort_desc('{1,3,2}'::int[]) = '{3,2,1}', 'sort_desc';
  assert icount('{1,2,3}'::int[]) = 3, 'icount';
  assert idx('{1,2,3}'::int[], 2) = 2, 'idx';
  assert subarray('{1,2,3,4}'::int[], 2, 2) = '{2,3}', 'subarray';
  assert ('{1,2,3}'::int[] + 4) = '{1,2,3,4}', 'array + element';
  assert ('{1,2,3}'::int[] & '{2,3,4}'::int[]) = '{2,3}', 'intersection';
  assert sort('{1,2,3}'::int[] | '{2,3,4}'::int[]) = '{1,2,3,4}', 'union';
  assert ('{1,2,3}'::int[] - '{2}'::int[]) = '{1,3}', 'difference';
  assert '{1,2,3}'::int[] @@ '1&2&!4'::query_int, 'query_int match';
  assert not ('{1,2,3}'::int[] @@ '1&4'::query_int), 'query_int mismatch';

  for q in select * from (values
      ('&& ''{9}''', 10),
      ('@> ''{9,6}''', 1),
      ('<@ ''{0,1,2}''', 14),
      ('@@ ''9|6''::query_int', 31),
      ('@@ ''(9|6)&!9''::query_int', 21),
      ('@> ''{99}''', 0)
    ) as t (pred, expected) loop
    foreach col in array array['g', 'n'] loop
      qry := format('select array_agg(id order by id) from ts_ext_intarray.arrs where %I %s', col, q.pred);
      set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
      execute qry into got;
      set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
      execute qry into want;
      assert got is not distinct from want, format('%s %s: index %s vs seq scan %s', col, q.pred, got, want);
      assert coalesce(cardinality(want), 0) = q.expected, format('%s %s: %s rows, expected %s', col, q.pred, coalesce(cardinality(want), 0), q.expected);
    end loop;
  end loop;
end $$;

commit;

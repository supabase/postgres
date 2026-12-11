-- ext_seg verify: read-only; seg operators with literal answers, and the GiST
-- index agrees with a seq scan.
begin transaction read only;
set local search_path = ts_ext_seg, extensions, public;

do $$
declare
  q record;
  qry text;
  got int[];
  want int[];
begin
  assert (select count(*) from ts_ext_seg.segs) = 100, 'segs has 100 rows';
  assert (select s::text from ts_ext_seg.segs where id = 2) = '2 .. 5', 'seg text for id 2';
  assert seg_lower('1..3'::seg) = 1 and seg_upper('1..3'::seg) = 3, 'seg_lower / seg_upper';
  assert seg_center('1..3'::seg) = 2, 'seg_center';
  assert '1..3'::seg && '2..5'::seg, '&& overlap';
  assert '1..5'::seg @> '2..3'::seg and '2..3'::seg <@ '1..5'::seg, '@> and <@';
  assert '1..3'::seg << '4..5'::seg and '4..5'::seg >> '1..3'::seg, '<< and >>';
  assert not ('1..3'::seg && '4..5'::seg), 'disjoint segments do not overlap';
  assert '1..3'::seg = '1..3'::seg and '1..3'::seg < '1..4'::seg, 'seg = and < ';
  assert '~5'::seg::text = '~5', 'seg approximate-value text';

  for q in select * from (values
      ('s && ''10..12''::seg', 6),
      ('s @> ''20..21''::seg', 3),
      ('s <@ ''5..10''::seg', 3),
      ('s << ''10..12''::seg', 6),
      ('s >> ''96..97''::seg', 3),
      ('s = ''50..53''::seg', 1)
    ) as t (pred, expected) loop
    qry := format('select array_agg(id order by id) from ts_ext_seg.segs where %s', q.pred);
    set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
    execute qry into got;
    set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
    execute qry into want;
    assert got is not distinct from want, format('%s: index %s vs seq scan %s', q.pred, got, want);
    assert coalesce(cardinality(want), 0) = q.expected, format('%s: %s rows, expected %s', q.pred, coalesce(cardinality(want), 0), q.expected);
  end loop;
end $$;

commit;

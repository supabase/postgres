-- ext_ltree verify: read-only; ltree operators with literal answers, and the
-- GiST and btree indexes agree with a seq scan.
begin transaction read only;
set local search_path = ts_ext_ltree, extensions, public;

do $$
declare
  q record;
  qry text;
  got int[];
  want int[];
begin
  assert (select count(*) from ts_ext_ltree.tree) = 112, 'tree has 112 rows';
  assert (select path::text from ts_ext_ltree.tree where id = 11) = 'Top.Collections.Pictures.Astronomy.Stars', 'ltree text round trip';
  assert (select nlevel(path) from ts_ext_ltree.tree where id = 11) = 5, 'nlevel';
  assert (select subpath(path, 1, 2)::text from ts_ext_ltree.tree where id = 11) = 'Collections.Pictures', 'subpath';
  assert (select subltree(path, 2, 4)::text from ts_ext_ltree.tree where id = 11) = 'Pictures.Astronomy', 'subltree';
  assert index('a.b.c.b'::ltree, 'b'::ltree) = 1, 'index()';
  assert lca('a.b.c'::ltree, 'a.b.d'::ltree)::text = 'a.b', 'lca';
  assert ('a.b'::ltree || 'c.d'::ltree)::text = 'a.b.c.d', 'ltree concatenation';
  assert 'a.b'::ltree @> 'a.b.c'::ltree and 'a.b.c'::ltree <@ 'a.b'::ltree, '@> and <@';
  assert not ('a.b'::ltree @> 'a.c'::ltree), 'non-ancestor';
  assert 'a.b.c'::ltree ~ '*.b.*'::lquery, 'lquery match';
  assert 'a.b.c'::ltree @ 'b & !x'::ltxtquery, 'ltxtquery match';
  assert text2ltree('x.y')::text = 'x.y' and ltree2text('x.y'::ltree) = 'x.y', 'text2ltree / ltree2text';

  for q in select * from (values
      ('path <@ ''Top.Science''', 4),
      ('path @> ''Top.Collections.Pictures.Astronomy.Stars''', 5),
      ('path ~ ''*.Astronomy.*''', 6),
      ('path ~ ''Top.*{2}''', 3),
      ('path ~ ''Top.Bulk.b3.*''', 10),
      ('path ? array[''Top.Hobbies.*'', ''Top.Science'']::lquery[]', 3),
      ('path @ ''Astronomy & Stars''', 1),
      ('path = ''Top.Hobbies''', 1),
      ('path <@ ''Top.Bulk'' and path ~ ''*.n7''', 1)
    ) as t (pred, expected) loop
    qry := format('select array_agg(id order by id) from ts_ext_ltree.tree where %s', q.pred);
    set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
    execute qry into got;
    set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
    execute qry into want;
    assert got is not distinct from want, format('%s: index %s vs seq scan %s', q.pred, got, want);
    assert coalesce(cardinality(want), 0) = q.expected, format('%s: %s rows, expected %s', q.pred, coalesce(cardinality(want), 0), q.expected);
  end loop;
end $$;

commit;

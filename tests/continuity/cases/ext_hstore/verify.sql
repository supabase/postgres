-- ext_hstore verify: read-only; operators and functions give literal answers,
-- and the GIN and GiST indexes agree with a seq scan.
begin transaction read only;
set local search_path = ts_ext_hstore, extensions, public;

do $$
declare
  col text;
  qry text;
  want int[];
  got int[];
  q record;
begin
  assert (select count(*) from ts_ext_hstore.docs) = 100, 'docs has 100 rows';
  assert (select g -> 'k2' from ts_ext_hstore.docs where id = 7) = '7', 'g -> k2 for id 7';
  assert (select g -> 'sq' from ts_ext_hstore.docs where id = 10) = '100', 'g -> sq for id 10';
  assert (select g -> 'sq' from ts_ext_hstore.docs where id = 9) is null, 'g -> sq is null for odd id';
  assert (select g::text from ts_ext_hstore.docs where id = 3) = '"g"=>"0", "k3"=>"3"', 'hstore text for id 3';
  assert (select akeys(g) from ts_ext_hstore.docs where id = 4) = '{g,k4,sq}', 'akeys for id 4';
  assert (select avals(g) from ts_ext_hstore.docs where id = 4) = '{1,4,16}', 'avals for id 4';
  assert (select sum(cardinality(akeys(g))) from ts_ext_hstore.docs) = 250, 'total key count is 250';
  assert (select sum((g -> ('k' || (id % 5)))::int) from ts_ext_hstore.docs) = 5050, 'k(id%5) values sum to 5050';
  assert (select count(*) from ts_ext_hstore.docs where g ? 'sq') = 50, '? sq counts 50';
  assert (select count(*) from ts_ext_hstore.docs where g @> 'g=>0') = 33, '@> g=>0 counts 33';
  assert 'a=>1,b=>2'::hstore || 'b=>3,c=>4'::hstore = '"a"=>"1", "b"=>"3", "c"=>"4"'::hstore, 'hstore concatenation';
  assert ('a=>1,b=>2'::hstore - 'a'::text) = 'b=>2'::hstore, 'hstore delete key';
  assert (select hstore_to_array('x=>1'::hstore)) = '{x,1}', 'hstore_to_array';
  assert (select hstore_to_json('x=>1,y=>2'::hstore)::jsonb) = '{"x":"1","y":"2"}', 'hstore_to_json';

  -- GIN (column g) and GiST (column s) vs seq scan
  for q in select * from (values
      ('? ''sq''', 50), ('?| array[''k0'',''sq'']', 60), ('?& array[''k0'',''g'']', 20),
      ('@> ''g=>1''', 34), ('@> ''k3=>13''', 1), ('@> ''k4=>4,g=>1''', 1), ('@> ''nokey=>1''', 0)
    ) as t (pred, expected) loop
    foreach col in array array['g', 's'] loop
      qry := format('select array_agg(id order by id) from ts_ext_hstore.docs where %I %s', col, q.pred);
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

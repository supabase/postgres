-- core_json verify: read-only. (1) stored values read back normalised exactly
-- as jsonb defines; (2) every GIN-supported operator returns the literal
-- expected ids through each index AND through a seq scan (no EXPLAIN);
-- (3) pure operators / jsonpath over the stored docs. 12 docs in both tables.
begin transaction read only;

do $$
declare
  d jsonb;
begin
  assert (select count(*) from ts_core_json.docs_ops) = 12, 'docs_ops has 12 rows';
  assert (select count(*) from ts_core_json.docs_pp) = 12, 'docs_pp has 12 rows';
  assert not exists (select 1 from ts_core_json.docs_ops o full join ts_core_json.docs_pp p using (id)
                      where o.doc is distinct from p.doc), 'both tables hold identical docs';
  assert (select count(*) from pg_index where indrelid in ('ts_core_json.docs_ops'::regclass, 'ts_core_json.docs_pp'::regclass)
            and indisvalid and indisready) = 5, 'five valid indexes (2 pkeys, 2 gin, 1 btree)';

  assert (select md5(string_agg(id || ':' || doc::text, '|' order by id)) from ts_core_json.docs_ops) = '9cd10204cea20ca22bee45019b78949a', 'fingerprint of every stored document (catches any single changed doc)';

  -- stored text form: keys sorted by (length, bytes), duplicate key -> last wins
  assert (select doc::text from ts_core_json.docs_ops where id = 4) = '{"a": 2, "b": 3}',
         'duplicate keys: last wins, keys ordered; got ' || (select doc::text from ts_core_json.docs_ops where id = 4);
  assert (select doc::text from ts_core_json.docs_ops where id = 1)
         = '{"age": 30, "addr": {"zip": "75001", "city": "Paris"}, "name": "alice", "tags": ["a", "b"]}',
         'key order normalisation (length then bytes); got ' || (select doc::text from ts_core_json.docs_ops where id = 1);
  assert (select doc::text from ts_core_json.docs_ops where id = 11) = '{}', 'empty object';
  assert (select doc::text from ts_core_json.docs_ops where id = 6) = '"a scalar"', 'scalar';

  -- numerics keep their digits; exponent form is expanded; 25.0 keeps its scale but equals 25
  select doc into d from ts_core_json.docs_ops where id = 5;
  assert d ->> 'big' = '12345678901234567890.123456789', 'big numeric kept every digit, got ' || (d ->> 'big');
  assert d ->> 'neg' = '-0.0010', 'trailing zeros kept, got ' || (d ->> 'neg');
  assert d ->> 'exp' = '1000', 'exponent expanded, got ' || (d ->> 'exp');
  assert (d -> 'big')::numeric = 12345678901234567890.123456789::numeric, 'big cast to numeric exact';
  assert d ->> 'u' = 'éA', 'unicode escapes decoded, got ' || (d ->> 'u');
  assert length(d ->> 'u') = 2 and ascii(d ->> 'u') = 233, 'decoded as U+00E9 U+0041';
  assert (select doc ->> 'age' from ts_core_json.docs_ops where id = 2) = '25.0', 'age 25.0 keeps its scale';
  assert '{"age":25.0}'::jsonb = '{"age":25}'::jsonb, '25.0 equals 25 in jsonb comparison';
  assert (select doc -> 'age' from ts_core_json.docs_ops where id = 3) = 'null'::jsonb, 'json null stays null, not SQL NULL';
  assert (select doc ->> 'age' from ts_core_json.docs_ops where id = 3) is null, '->> of json null is SQL NULL';

  -- re-parsing the output yields the same value (text round trip)
  assert not exists (select 1 from ts_core_json.docs_ops where doc::text::jsonb is distinct from doc), 'text round trip';
  assert not exists (select 1 from ts_core_json.docs_ops where jsonb_pretty(doc)::jsonb is distinct from doc), 'jsonb_pretty round trip';

  -- #> / #>> / -> / jsonb_typeof
  assert (select doc #> '{addr,city}' from ts_core_json.docs_ops where id = 1) = '"Paris"', '#> nested';
  assert (select doc #>> '{items,1,sku}' from ts_core_json.docs_ops where id = 8) = 'y2', '#>> through array index';
  assert (select doc #>> '{items,-1,sku}' from ts_core_json.docs_ops where id = 8) = 'y2', 'negative array index';
  assert (select doc #> '{nope,x}' from ts_core_json.docs_ops where id = 1) is null, '#> missing path is NULL';
  assert (select doc -> 2 ->> 'k' from ts_core_json.docs_ops where id = 7) = 'v', 'array element access';
  assert (select array_agg(jsonb_typeof(doc) order by id) from ts_core_json.docs_ops where id in (6, 7, 11))
         = array['string', 'array', 'object'], 'jsonb_typeof';
end $$;

-- GIN vs seq scan, per operator class
do $$
declare
  q record;
  sql text;
  a int[];
  b int[];
begin
  for q in
    select * from (values
      -- table, predicate, expected ids
      ('docs_ops', $q$doc @> '{"tags":["b"]}'$q$,                           array[1, 2]),
      ('docs_pp',  $q$doc @> '{"tags":["b"]}'$q$,                           array[1, 2]),
      ('docs_ops', $q$doc @> '{"addr":{"city":"Paris"}}'$q$,                array[1]),
      ('docs_pp',  $q$doc @> '{"addr":{"city":"Paris"}}'$q$,                array[1]),
      ('docs_ops', $q$doc @> '{"age":25}'$q$,                               array[2, 12]),
      ('docs_pp',  $q$doc @> '{"age":25}'$q$,                               array[2, 12]),
      ('docs_ops', $q$doc @> '{"age":null}'$q$,                             array[3]),
      ('docs_pp',  $q$doc @> '{"age":null}'$q$,                             array[3]),
      ('docs_ops', $q$doc @> '{}'$q$,                                       array[1, 2, 3, 4, 5, 8, 9, 10, 11, 12]),
      ('docs_ops', $q$doc @> '"a scalar"'$q$,                               array[6]),
      ('docs_ops', $q$doc @> '[{"k":"v"}]'$q$,                              array[7]),
      ('docs_pp',  $q$doc @> '[1]'$q$,                                      array[7]),
      ('docs_ops', $q$doc @> '{"items":[{"sku":"x1"}]}'$q$,                 array[8]),
      ('docs_pp',  $q$doc @> '{"items":[{"sku":"x1"}]}'$q$,                 array[8]),
      ('docs_ops', $q$doc ? 'active'$q$,                                    array[3]),
      ('docs_ops', $q$doc ? 'b'$q$,                                         array[4]),
      ('docs_ops', $q$doc ? 'k'$q$,                                         array[]::int[]),
      ('docs_ops', $q$doc ? 'a scalar'$q$,                                  array[6]),
      ('docs_ops', $q$doc ?| array['zip', 'active', 'bad']$q$,              array[3, 9, 10]),
      ('docs_ops', $q$doc ?& array['name', 'age']$q$,                       array[1, 2, 3]),
      ('docs_ops', $q$doc ?& array['bad', 'coauthors']$q$,                  array[9, 10]),
      ('docs_ops', $q$doc ? 'tags'$q$,                                      array[1, 2, 3]),
      ('docs_ops', $q$doc ->> 'name' = 'bob'$q$,                            array[2]),
      ('docs_ops', $q$doc ->> 'name' >= 'b' and doc ->> 'name' < 'c'$q$,    array[2]),
      -- jsonpath @? / @@ (the failure class in nix/tests/sql/jsonpath_gin_lookup.sql)
      ('docs_ops', $q$doc @@ 'strict $ == "a scalar"'::jsonpath$q$,                   array[6]),
      ('docs_pp',  $q$doc @@ 'strict $ == "a scalar"'::jsonpath$q$,                   array[6]),
      ('docs_ops', $q$doc @@ '$.age == "25".double()'::jsonpath$q$,                   array[2, 12]),
      ('docs_pp',  $q$doc @@ '$.age == "25".double()'::jsonpath$q$,                   array[2, 12]),
      ('docs_ops', $q$doc @@ '!(!($.bad == false) && $.coauthors == 98)'::jsonpath$q$, array[1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12]),
      ('docs_pp',  $q$doc @@ '!(!($.bad == false) && $.coauthors == 98)'::jsonpath$q$, array[1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12]),
      ('docs_ops', $q$doc @@ '$.bad == true && $.coauthors == 98'::jsonpath$q$,       array[10]),
      ('docs_pp',  $q$doc @@ '$.bad == true && $.coauthors == 98'::jsonpath$q$,       array[10]),
      ('docs_ops', $q$doc @? '$.items[*] ? (@.sku == "y2")'::jsonpath$q$,             array[8]),
      ('docs_pp',  $q$doc @? '$.items[*] ? (@.sku == "y2")'::jsonpath$q$,             array[8]),
      ('docs_ops', $q$doc @? '$.addr.city'::jsonpath$q$,                              array[1, 2]),
      ('docs_pp',  $q$doc @? '$.addr.city'::jsonpath$q$,                              array[1, 2]),
      ('docs_ops', $q$doc @? 'strict $.tags[*] ? (@ == "c")'::jsonpath$q$,            array[2]),
      ('docs_pp',  $q$doc @@ '$.tags[*] == "c"'::jsonpath$q$,                         array[2]),
      ('docs_ops', $q$doc @@ '$.name starts with "a"'::jsonpath$q$,                   array[1]),
      ('docs_ops', $q$doc @@ '$.items[*].qty > 3'::jsonpath$q$,                       array[8])
    ) as v (tbl, pred, expected)
  loop
    sql := format('select coalesce(array_agg(id order by id), ''{}'') from (select id from ts_core_json.%I where %s offset 0) s', q.tbl, q.pred);
    set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off; set local enable_indexonlyscan = off;
    execute sql into a;
    set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on; set local enable_indexonlyscan = on;
    execute sql into b;
    assert a = q.expected, format('%s where %s: seq scan gave %s, expected %s', q.tbl, q.pred, a, q.expected);
    assert b = q.expected, format('%s where %s: index scan gave %s, expected %s (seq scan %s)', q.tbl, q.pred, b, q.expected, a);
  end loop;
end $$;

-- jsonpath over stored docs
do $$
declare
  r jsonb;
  rs jsonb[];
begin
  select array_agg(x order by ord) into rs
    from jsonb_path_query((select doc from ts_core_json.docs_ops where id = 8), '$.items[*] ? (@.qty >= $min).sku', '{"min": 2}') with ordinality as t (x, ord);
  assert rs = array['"x1"', '"y2"']::jsonb[], 'jsonpath with vars: ' || rs::text;
  select array_agg(x order by ord) into rs
    from jsonb_path_query((select doc from ts_core_json.docs_ops where id = 8), '$.items[*] ? (@.qty > $min).sku', '{"min": 2}') with ordinality as t (x, ord);
  assert rs = array['"y2"']::jsonb[], 'jsonpath vars strict gt: ' || rs::text;
  assert jsonb_path_query_array((select doc from ts_core_json.docs_ops where id = 8), '$.items[*].price') = '[9.99, 1.5]',
         'prices keep their digits';
  assert jsonb_path_query_first((select doc from ts_core_json.docs_ops where id = 8), '$.items[*].price.floor()') = '9', 'floor()';
  assert jsonb_path_query_array((select doc from ts_core_json.docs_ops where id = 1), '$.tags[*]') = '["a", "b"]', 'wildcard array';
  assert jsonb_path_match((select doc from ts_core_json.docs_ops where id = 9), '$.ts.datetime() > "2024-12-31T00:00:00+00:00".datetime()'), 'datetime() compare, true';
  assert not jsonb_path_match((select doc from ts_core_json.docs_ops where id = 8), '$.ts.datetime() > "2024-12-31T00:00:00+00:00".datetime()'), 'datetime() compare, false';
  assert (select count(*) from ts_core_json.docs_ops where jsonb_path_exists(doc, '$ ? (@.ts.datetime() > "2024-06-01T00:00:00+00:00".datetime())')) = 1,
         'only doc 9 is after mid 2024';
  assert (select jsonb_path_query_first(doc, '$.ts.datetime().type()') from ts_core_json.docs_ops where id = 8) = '"timestamp with time zone"', 'datetime().type()';
  -- lax vs strict: lax unwraps arrays and swallows missing keys; strict raises
  assert jsonb_path_query_array((select doc from ts_core_json.docs_ops where id = 8), 'lax $.items.sku') = '["x1", "y2"]', 'lax auto-unwraps arrays';
  begin
    perform jsonb_path_query((select doc from ts_core_json.docs_ops where id = 8), 'strict $.items.sku');
    assert false, 'strict mode must raise on a missing key on an array';
  exception when others then
    assert sqlstate = '22039' or sqlstate = '2203A', 'strict error class, got ' || sqlstate || ' ' || sqlerrm;
  end;
  assert jsonb_path_query_array((select doc from ts_core_json.docs_ops where id = 1), 'lax $.nope') = '[]', 'lax missing key is empty';
  assert jsonb_path_query_array((select doc from ts_core_json.docs_ops where id = 1), 'strict $.nope', silent => true) = '[]', 'silent swallows the strict error';
  assert (select jsonb_path_match(doc, '$.age > 26') from ts_core_json.docs_ops where id = 1), 'jsonb_path_match';
  assert (select jsonb_path_query_first(doc, '$.big + 1') from ts_core_json.docs_ops where id = 5) = '12345678901234567891.123456789', 'jsonpath numeric arithmetic is exact';
end $$;

commit;

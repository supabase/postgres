-- core_json exercise: self-contained json/jsonb behaviour. Stateless operators
-- and functions, a private rolled-back GIN table, and error classes. PG17-only
-- features (SQL/JSON constructors, JSON_TABLE, JSON_QUERY...) run behind \if.
begin;

do $$
begin
  -- construction and manipulation
  assert jsonb_build_object('b', 1, 'a', 'x') = '{"a": "x", "b": 1}', 'jsonb_build_object';
  assert jsonb_build_array(1, 'two', null, true)::text = '[1, "two", null, true]', 'jsonb_build_array text';
  assert to_jsonb(12.50::numeric)::text = '12.50', 'numeric scale kept through to_jsonb';
  assert to_jsonb('2024-03-10 01:02:03'::timestamp)::text = '"2024-03-10T01:02:03"', 'timestamp to_jsonb';
  assert to_jsonb(array[1, 2, 3]) = '[1, 2, 3]', 'array to_jsonb';
  assert ('{"a":1,"b":{"c":2}}'::jsonb || '{"b":{"d":3}}')::text = '{"a": 1, "b": {"d": 3}}', '|| is shallow';
  assert ('{"a":1,"b":2}'::jsonb - 'a') = '{"b": 2}', '- key';
  assert ('["a","b","c"]'::jsonb - 1) = '["a", "c"]', '- index';
  assert ('{"a":{"b":[1,2,3]}}'::jsonb #- '{a,b,1}') = '{"a": {"b": [1, 3]}}', '#- path';
  assert jsonb_set('{"a":[1,2]}', '{a,5}', '9') = '{"a": [1, 2, 9]}', 'jsonb_set past the end appends';
  assert jsonb_set('{"a":1}', '{b,c}', '1', true) = '{"a": 1}', 'jsonb_set does not create missing parents';
  assert jsonb_insert('{"a":[1,2]}', '{a,0}', '0') = '{"a": [0, 1, 2]}', 'jsonb_insert';
  assert jsonb_strip_nulls('{"a":null,"b":[1,null],"c":{"d":null}}') = '{"b": [1, null], "c": {}}', 'jsonb_strip_nulls';
  assert (select jsonb_agg(x order by x) from generate_series(3, 1, -1) x) = '[1, 2, 3]', 'jsonb_agg';
  assert (select jsonb_object_agg(k, v order by k) from (values ('b', 2), ('a', 1)) as t (k, v)) = '{"a": 1, "b": 2}', 'jsonb_object_agg';
  assert (select array_agg(key order by key) from jsonb_object_keys('{"b":1,"a":2,"c":3}') key) = array['a', 'b', 'c'], 'jsonb_object_keys sorted';
  assert (select array_agg(key || '=' || value order by key) from jsonb_each_text('{"a":1,"b":"x"}')) = array['a=1', 'b=x'], 'jsonb_each_text';
  assert (select count(*) from jsonb_array_elements('[1,[2,3],{"a":4}]')) = 3, 'jsonb_array_elements';
  assert (select x from jsonb_to_record('{"x":7,"y":"s"}') as t (x int, y text)) = 7, 'jsonb_to_record';
  assert (select y from jsonb_to_recordset('[{"x":1,"y":"p"},{"x":2,"y":"q"}]') as t (x int, y text) order by x desc limit 1) = 'q', 'jsonb_to_recordset';
  assert jsonb_array_length('[1,2,3]') = 3, 'jsonb_array_length';
  assert '{"a":1,"b":2}'::jsonb @> '{"a":1}' and '{"a":1}'::jsonb <@ '{"a":1,"b":2}', '@> and <@';
  assert '[1,2,3]'::jsonb @> '[]'::jsonb, 'array contains the empty array';
  assert '{"a":1,"b":2}'::jsonb ?| array['x', 'b'] and not '{"a":1}'::jsonb ?& array['a', 'b'], '?| and ?&';
  assert '"a"'::jsonb ? 'a', '? matches a top-level string scalar';
  assert not '{"a":["b"]}'::jsonb ? 'b', '? does not look inside nested arrays';
  assert '{"a":1}'::jsonb > '[1, 2]'::jsonb and '[1, 2]'::jsonb > '"s"'::jsonb and '"s"'::jsonb > 'null'::jsonb, 'btree order across types: object > array > string > null';
  assert '{"a": 1, "b": 2}'::jsonb = '{"b":2,"a":1.0}'::jsonb, 'key order and numeric scale do not affect equality';

  -- jsonpath: vars, lax/strict, filters, methods
  assert jsonb_path_query_array('[1,2,3,4,5]', '$[*] ? (@ > $lo && @ < $hi)', '{"lo": 1, "hi": 5}') = '[2, 3, 4]', 'vars';
  assert jsonb_path_query_array('{"a":[{"b":1},{"b":2}]}', '$.a[*].b ? (@ == 2)') = '[2]', 'filter on path result';
  assert jsonb_path_query_array('[1.5, 2.5, -3.5]', '$[*].abs().ceiling()') = '[2, 3, 4]', 'abs() and ceiling()';
  assert jsonb_path_query_array('["12", 3, "x4"]', '$[*] ? (@.type() == "string").size()') = '[1, 1]'::jsonb, 'size() of scalars in lax mode is 1';
  assert jsonb_path_query_first('[10, 20, 30]', '$[last]') = '30', 'last';
  assert jsonb_path_query_first('[10, 20, 30]', '$[1 to 2]') = '20', 'range subscript first';
  assert jsonb_path_query_array('{"a":1,"b":"x"}', '$.keyvalue().key') = '["a", "b"]', 'keyvalue()';
  assert jsonb_path_query_first('"2024-03-10"', '$.datetime("YYYY-MM-DD")')::text = '"2024-03-10"', 'datetime(template)';
  assert jsonb_path_query_first('"2024-03-10"', '$.datetime("YYYY-MM-DD").type()') = '"date"', 'datetime(template) type is date';
  assert jsonb_path_query_first('"2024-03-10T12:00:00+05:30"', '$.datetime().type()') = '"timestamp with time zone"', 'datetime() recognises tz timestamp';
  assert jsonb_path_query_first('"12:30:00"', '$.datetime().type()') = '"time without time zone"', 'datetime() recognises time';
  assert jsonb_path_match('"2024-03-10T12:00:00+00:00"', '$.datetime() == "2024-03-10T17:30:00+05:30".datetime()'), 'datetime values compare as instants';
  assert jsonb_path_query_first('"abc"', '$ like_regex "^a.c$"') = 'true', 'like_regex';
  assert jsonb_path_query_first('"abC"', '$ like_regex "^abc$" flag "i"') = 'true', 'like_regex flag i';
  assert jsonb_path_query_first('{"x": null}', '$.x') = 'null', 'null is a value in a path result';
  assert jsonb_path_query_first('{"x": 1}', '$.x ? (@ == $v)', '{"v": 1.0}') = '1', 'numeric var equality across scale';
  begin
    perform jsonb_path_query('{"a":1}', 'strict $.b');
    assert false, 'strict missing key must raise';
  exception when others then
    assert sqlstate = '22017' or sqlstate = '22039' or sqlstate = '2203A' or sqlstate = '22033',
           'strict error code was ' || sqlstate || ' ' || sqlerrm;
  end;
  begin
    perform '$.a ? (@ ==)'::jsonpath;
    assert false, 'bad jsonpath must raise';
  exception when syntax_error then null;
  end;
  begin
    perform jsonb_path_query('{}', '$.a + 1', '{}');
    perform jsonb_path_query('{"a":"x"}', '$.a + 1');
    perform jsonb_path_query('{"a":"x"}', 'strict $.a + 1');
    assert false, 'string + 1 in strict mode must raise';
  exception when others then
    assert sqlstate in ('22034', '22038', '22039', '2203A', '22036'), 'arith error code was ' || sqlstate || ' ' || sqlerrm;
  end;

  -- input errors and edge cases
  begin
    perform '{"a":'::jsonb;
    assert false, 'truncated json must fail';
  exception when invalid_text_representation then null;
  end;
  begin
    perform '"\u0000"'::jsonb;
    assert false, 'jsonb refuses \u0000';
  exception when others then
    assert sqlstate in ('22P05', '22P02'), '\u0000 error code was ' || sqlstate || ' ' || sqlerrm;
  end;
  assert '"\u0000"'::json::text = '"\u0000"', 'json (text type) keeps \u0000 verbatim';
  assert '{"b":1,"a":2,"b":3}'::json::text = '{"b":1,"a":2,"b":3}', 'json keeps text, duplicates and order verbatim';
  assert '{"a":1, "a":2}'::jsonb ->> 'a' = '2', 'jsonb duplicate key last wins';
  assert ('"😀"'::jsonb #>> '{}') = chr(128512) and ('"😀"'::jsonb #>> '{}') = '😀', 'surrogate pair escape decodes to one code point';
  assert '1e400'::jsonb::text = '1' || repeat('0', 400), '1e400 expands to 401 digits';
  assert '0.000001'::jsonb::text = '0.000001', 'small number kept';
  assert ('[' || repeat('[', 200) || repeat(']', 200) || ']')::jsonb is not null, 'nesting depth 201 accepted';
  assert (jsonb_typeof('1'::jsonb), jsonb_typeof('null'::jsonb), jsonb_typeof('true'::jsonb)) = ('number', 'null', 'boolean'), 'typeof scalars';

end $$;

-- GIN on a private table: index path equals seq path
do $$
declare
  t text := 'tsx_core_json_' || pg_backend_pid();
  p text;
  n1 bigint; s1 bigint; n2 bigint; s2 bigint;
begin
  execute format('create table %I (id int, doc jsonb)', t);
  execute format($i$insert into %I select i, jsonb_build_object('k', i %% 7, 'tags', jsonb_build_array('t' || (i %% 5), 'u' || (i %% 3)),
    'nested', jsonb_build_object('z', i %% 2 = 0)) from generate_series(1, 300) i$i$, t);
  execute format('create index %I on %I using gin (doc jsonb_ops)', t || '_a', t);
  execute format('analyze %I', t);
  foreach p in array array[
      $q$doc @> '{"k": 3}'$q$, $q$doc @> '{"tags": ["t1", "u2"]}'$q$, $q$doc @> '{"nested": {"z": true}, "k": 0}'$q$,
      $q$doc ? 'nested'$q$, $q$doc ?| array['zz', 'nested']$q$, $q$doc ?& array['k', 'nested']$q$,
      $q$doc @? '$.tags[*] ? (@ == "u1")'::jsonpath$q$, $q$doc @@ '$.k > 4 && $.nested.z == false'::jsonpath$q$]
  loop
    set local enable_seqscan = on; set local enable_bitmapscan = off; set local enable_indexscan = off;
    execute format('select count(*), coalesce(sum(id), 0) from %I where %s', t, p) into n1, s1;
    set local enable_seqscan = off; set local enable_bitmapscan = on; set local enable_indexscan = on;
    execute format('select count(*), coalesce(sum(id), 0) from %I where %s', t, p) into n2, s2;
    assert n1 > 0, p || ' matched nothing';
    assert (n1, s1) = (n2, s2), format('%s: seq (%s rows, id sum %s) vs index (%s rows, id sum %s)', p, n1, s1, n2, s2);
  end loop;
  -- fixed counts that follow from the generator
  execute format($i$select count(*) from %I where doc @> '{"k": 3}'$i$, t) into n1;
  assert n1 = 43, 'k = 3 for i = 3, 10, ..., 297 is 43 rows, got ' || n1;
  execute format($i$select count(*) from %I where doc @@ '$.k > 4 && $.nested.z == false'::jsonpath$i$, t) into n1;
  assert n1 = 43, 'k in (5, 6) and i odd: expected 43 rows, got ' || n1;
end $$;

-- PG17: SQL/JSON constructors and query functions
select current_setting('server_version_num')::int >= 170000 as is17 \gset
\if :is17
do $$
begin
  assert JSON_EXISTS(jsonb '{"a":[1,2,3]}', '$.a[*] ? (@ > 2)'), 'JSON_EXISTS';
  assert JSON_VALUE(jsonb '{"a":{"b":"x"}}', '$.a.b') = 'x', 'JSON_VALUE';
  assert JSON_VALUE(jsonb '{"a":5}', '$.a' returning int) = 5, 'JSON_VALUE returning int';
  assert JSON_QUERY(jsonb '{"a":[1,2]}', '$.a' with wrapper)::text = '[[1, 2]]', 'JSON_QUERY with wrapper';
  assert JSON_VALUE(jsonb '{"a":"x"}', '$.zz' default 'dflt' on empty) = 'dflt', 'JSON_VALUE default on empty';
  assert JSON('{"a":1}')::text = '{"a":1}', 'JSON() keeps text';
  -- Known bad input, deliberately not exercised: JSON_SERIALIZE(jsonb_value) returns the
  -- one-byte jsonb version marker (hex 01) instead of text on stock PostgreSQL 17.0-17.12
  -- and 18.7 (upstream bug). Only json input is serialized here.
  assert JSON_SERIALIZE('{"b":1,"a":2}'::json) = '{"b":1,"a":2}', 'JSON_SERIALIZE of json keeps text';
  assert JSON_OBJECT('a': 1, 'b': 'x')::text = '{"a" : 1, "b" : "x"}', 'JSON_OBJECT text form, got ' || JSON_OBJECT('a': 1, 'b': 'x')::text;
  assert JSON_ARRAY(1, 'x', null null on null)::text = '[1, "x", null]', 'JSON_ARRAY, got ' || JSON_ARRAY(1, 'x', null null on null)::text;
  assert (select jsonb '{"a":1}' is json object), 'IS JSON OBJECT';
  assert (select '[1' is json) is false, 'IS JSON on bad text';
  assert (select array_agg(id || ':' || v order by id)
            from JSON_TABLE(jsonb '[{"v":"p"},{"v":"q"}]', '$[*]' columns (id for ordinality, v text path '$.v')) as jt)
         = array['1:p', '2:q'], 'JSON_TABLE with ordinality';
  assert (select sum(q) from JSON_TABLE(jsonb '{"items":[{"q":2},{"q":5}]}', '$.items[*]' columns (q int path '$.q')) as jt) = 7, 'JSON_TABLE int column';
  assert jsonb_path_query_first(jsonb '"3.14159"', '$.decimal(4, 2)') = '3.14', 'PG17 .decimal() method';
  assert jsonb_path_query_first(jsonb '"42"', '$.integer()') = '42', 'PG17 .integer() method';
end $$;
\else
\echo continuity: core_json skipped: SQL/JSON constructors and JSON_TABLE (PostgreSQL < 17)
\endif

rollback;

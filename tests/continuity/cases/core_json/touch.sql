-- core_json touch: writes through the existing tables and GIN indexes and
-- checks lookups through the index see them; rolled back so verify.sql holds.
begin;
do $$
declare
  a int[];
begin
  insert into ts_core_json.docs_ops values (101, '{"name":"dave","tags":["z"],"addr":{"city":"Oslo"}}'), (102, '{"name":"erin","tags":["b","z"]}');
  insert into ts_core_json.docs_pp values (101, '{"name":"dave","tags":["z"],"addr":{"city":"Oslo"}}'), (102, '{"name":"erin","tags":["b","z"]}');
  update ts_core_json.docs_ops set doc = jsonb_set(doc, '{tags}', '["b","q"]') where id = 2;
  update ts_core_json.docs_pp  set doc = jsonb_set(doc, '{tags}', '["b","q"]') where id = 2;
  update ts_core_json.docs_ops set doc = doc || '{"active":false}' where id = 1;
  delete from ts_core_json.docs_ops where id = 3;
  delete from ts_core_json.docs_pp where id = 3;

  set local enable_seqscan = off;
  select array_agg(id order by id) into a from ts_core_json.docs_ops where doc @> '{"tags":["z"]}';
  assert a = array[101, 102], 'ops @> sees inserted rows, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_pp where doc @> '{"tags":["z"]}';
  assert a = array[101, 102], 'path_ops @> sees inserted rows, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_ops where doc @> '{"tags":["b"]}';
  assert a = array[1, 2, 102], 'ops @> after update, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_pp where doc @> '{"tags":["c"]}';
  assert a is null, 'path_ops no longer finds the replaced tag c, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_ops where doc ? 'active';
  assert a = array[1], 'ops ? after delete of doc 3 and update of doc 1, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_ops where doc ->> 'name' in ('dave', 'carol', 'alice');
  assert a = array[1, 101], 'btree expression index sees insert and delete, got ' || a::text;
  select array_agg(id order by id) into a from ts_core_json.docs_pp where doc @@ '$.tags[*] == "q"'::jsonpath;
  assert a = array[2], 'jsonpath @@ through path_ops after update, got ' || a::text;
  -- a duplicate primary key is still refused
  begin
    insert into ts_core_json.docs_ops values (1, '{}');
    assert false, 'duplicate id should be refused';
  exception when unique_violation then null;
  end;
end $$;
rollback;

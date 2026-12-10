-- ext_pg_jsonschema touch: the CHECK constraint created in setup keeps
-- accepting valid rows and rejecting invalid ones. Rolled back.
begin;
set local search_path = ts_ext_pg_jsonschema, extensions, public;
do $$
declare
  bad jsonb[] := array[
    '{"kind": "click"}',
    '{"kind": "tap", "count": 1}',
    '{"kind": "view", "count": -5}',
    '{"kind": "view", "count": 1, "extra": 1}',
    '{"kind": "view", "count": 1, "tags": [1]}',
    '[]',
    '"just a string"'];
  p jsonb;
  i int := 200;
begin
  insert into ts_ext_pg_jsonschema.events values (100, '{"kind": "click", "count": 3, "tags": ["x"]}');
  assert (select count(*) from ts_ext_pg_jsonschema.events) = 4, 'valid row inserted';

  foreach p in array bad loop
    i := i + 1;
    begin
      insert into ts_ext_pg_jsonschema.events values (i, p);
      assert false, 'invalid document was accepted: ' || p::text;
    exception when check_violation then
      assert sqlerrm like '%payload_matches_schema%', 'check violation names the constraint, got ' || sqlerrm;
    end;
  end loop;
  assert (select count(*) from ts_ext_pg_jsonschema.events) = 4, 'rejected rows were not stored';

  -- updates are checked as well
  begin
    update ts_ext_pg_jsonschema.events set payload = '{"kind": "view"}' where id = 1;
    assert false, 'update to an invalid document was accepted';
  exception when check_violation then
    null;
  end;
  update ts_ext_pg_jsonschema.events set payload = '{"kind": "view", "count": 99}' where id = 1;
  assert (select payload ->> 'count' from ts_ext_pg_jsonschema.events where id = 1) = '99', 'valid update accepted';
end $$;
rollback;

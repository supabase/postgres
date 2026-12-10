-- core_types touch: write through the existing types (enum, domains, composite,
-- ranges, arrays, jsonb) and their indexes, then roll back.
begin;
set local search_path to ts_core_types, public, extensions;
do $$
declare
  r text;
begin
  insert into items (id, mood, qty, addr, addrs, moods, valid, slots, score, scores, doc)
  values (7, 'meh', default, row('7 New', 'Nowhere', '70000'), array[row('a', 'b', '00001')::address],
          array['meh'::mood], '[2030-01-01,2030-01-10)', '{[1,3),[3,5)}', '[0,1]', '{[0,1]}', '{"name":"seven"}');
  assert (select qty from items where id = 7) = 1, 'domain default applied (posint default 1)';
  assert (select slots::text from items where id = 7) = '{[1,5)}', 'multirange normalized on insert';
  select string_agg(id::text, ',' order by mood, id) into r from items;
  assert r = '2,4,7,3,1,6,5', 'new row sorts by enum order (via index-eligible ORDER BY), got ' || r;

  begin
    insert into items (id, mood, addr) values (8, 'ok', row('x', 'y', 'ABCDE'));
    raise exception 'domain check inside a composite accepted a bad zip';
  exception when check_violation then null; end;
  begin
    insert into items (id, mood, qty) values (8, 'ok', 0);
    raise exception 'posint accepted 0';
  exception when check_violation then null; end;
  begin
    insert into items (id, mood, qty) values (8, 'ok', null);
    raise exception 'posint NOT NULL accepted null';
  exception when not_null_violation then null; end;
  begin
    insert into items (id, mood) values (8, 'angry');
    raise exception 'enum accepted an unknown label';
  exception when invalid_text_representation then null; end;
  begin
    insert into items (id, mood, valid) values (8, 'ok', '[5,1)'::daterange);
    raise exception 'range with lower > upper accepted';
  exception when data_exception then null; end;
  begin
    insert into items (id, mood, addrs) values (8, 'ok', array[row('a', 'b', 'nope')::address]);
    raise exception 'domain check inside composite array accepted a bad zip';
  exception when check_violation then null; end;

  -- update paths through each type
  update items set moods = array_append(moods, 'ecstatic') where id = 1;
  assert (select moods from items where id = 1) = '{happy,sad,ecstatic}', 'array_append on enum array';
  update items set doc = jsonb_set(doc, '{n,x}', '42') where id = 1;
  assert (select doc #>> '{n,x}' from items where id = 1) = '42', 'jsonb_set';
  assert (select count(*) from items where doc @> '{"n":{"x":42}}') = 1, 'gin index sees the update';
  update items set addr.city = 'Renamed' where id = 1;
  assert (select (addr).city from items where id = 1) = 'Renamed', 'composite field update';
  update items set slots = slots + '{[5,8)}'::int4multirange where id = 1;
  assert (select slots::text from items where id = 1) = '{[1,8),[10,20)}', 'multirange union';
  update items set mood = 'ecstatic' where id = 2;
  select string_agg(id::text, ',' order by mood, id) into r from items;
  assert r = '4,7,3,1,6,2,5', 'enum order after update, got ' || r;
  assert (select array_agg(id order by id) from items where valid @> '2030-01-05'::date) = '{2,5,7}', 'gist range index finds the new row (and the unbounded ones)';
end $$;
rollback;

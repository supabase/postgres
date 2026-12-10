-- ext_btree_gist touch: writes through the existing GiST indexes and proves the
-- exclusion constraint still rejects overlaps (and accepts non-overlaps), then
-- rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_btree_gist, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
  da numeric[];
begin
  insert into ts_ext_btree_gist.t (id, i4, i8, tx, tc, ts, tz, d, n, u, b, f8) values
    (1001, 999, 99999999999, 'new-row', 'new-row', '2030-06-15 12:00', '2030-06-15 12:00+00', '2030-06-15', 4242.5,
     '00000000-0000-0000-0000-000000000001', true, 1e6),
    (1002, -999, -99999999999, 'new-row-2', 'new-row-2', '1999-12-31 23:59', '1999-12-31 23:59+00', '1999-12-31', -4242.5,
     '00000000-0000-0000-0000-000000000002', false, -1e6);
  update ts_ext_btree_gist.t set i4 = 5000, i8 = 5000, tx = 'moved', tc = 'moved', ts = '2040-01-01', tz = '2040-01-01+00',
         d = '2040-01-01', n = 5000.125, u = '00000000-0000-0000-0000-000000000003', b = true, f8 = 5000.5 where id = 1;
  delete from ts_ext_btree_gist.t where id = 2;
  assert (select count(*) from ts_ext_btree_gist.t) = 401, '400 + 2 inserted - 1 deleted';

  for q in
    select * from (values
      ('inserted int4',      $q$i4 = 999$q$,                                          '{1001}'::bigint[]),
      ('inserted int4 neg',  $q$i4 < -500$q$,                                         '{1002}'),
      ('inserted int8',      $q$i8 > 90000000000$q$,                                  '{1001}'),
      ('inserted text',      $q$tx = 'new-row'$q$,                                    '{1001}'),
      ('inserted text C',    $q$tc >= 'new-row' and tc < 'o'$q$,                      '{1001,1002}'),
      ('inserted timestamp', $q$ts > '2030-01-01'$q$,                                 '{1,1001}'),
      ('inserted tz',        $q$tz < '2000-01-01+00'$q$,                              '{1002}'),
      ('inserted date',      $q$d = '2030-06-15'$q$,                                  '{1001}'),
      ('inserted numeric',   $q$n > 4000$q$,                                          '{1,1001}'),
      ('inserted uuid',      $q$u = '00000000-0000-0000-0000-000000000002'$q$,        '{1002}'),
      ('updated uuid',       $q$u = '00000000-0000-0000-0000-000000000003'$q$,        '{1}'),
      ('updated text',       $q$tc = 'moved'$q$,                                      '{1}'),
      ('updated float8',     $q$f8 > 1000$q$,                                         '{1,1001}'),
      ('old text is gone',   $q$tc = 'Alpha1' and id = 1$q$,                          '{}'),
      ('deleted uuid gone',  $q$u = md5('btree_gist-2')::uuid$q$,                     '{}'),
      ('multi after update', $q$i4 = 5000 and tc = 'moved'$q$,                        '{1}'),
      ('not equal sees insert', $q$i4 <> 999 and i4 > 500$q$,                         '{1}')
    ) as v (label, pred, expected)
  loop
    sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_btree_gist.t where ' || q.pred;
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute sql into b;
    perform set_config('enable_seqscan', 'on', true);
    perform set_config('enable_indexscan', 'off', true);
    perform set_config('enable_bitmapscan', 'off', true);
    execute sql into a;
    assert a = b, format('%s: index scan %s differs from seq scan %s', q.label, b, a);
    assert b = q.expected, format('%s: expected %s, got %s', q.label, q.expected, b);
  end loop;

  -- nearest neighbour sees the new rows
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  select array_agg(id) into a from (select id from ts_ext_btree_gist.t order by i4 <-> 1000 limit 1) s;
  assert a = '{1001}', 'nearest i4 to 1000 is the inserted 999, got ' || a::text;
  select array_agg(id) into a from (select id from ts_ext_btree_gist.t order by f8 <-> 5000 limit 1) s;
  assert a = '{1}', 'nearest f8 to 5000 is the updated 5000.5, got ' || a::text;

  -- exclusion constraint: room 1 has 2021-01-01..2021-01-02 booked
  begin
    insert into ts_ext_btree_gist.bookings (id, room, during)
    values (100, 1, tsrange('2021-01-01 12:00', '2021-01-01 13:00'));
    raise exception 'exclusion constraint should have rejected an overlapping booking';
  exception when exclusion_violation then null;
  end;
  insert into ts_ext_btree_gist.bookings (id, room, during)
  values (101, 1, tsrange('2021-01-02', '2021-01-03'));             -- adjacent, in the gap
  insert into ts_ext_btree_gist.bookings (id, room, during)
  values (102, 4, tsrange('2021-01-01 12:00', '2021-01-01 13:00'));  -- same time, other room
  begin
    insert into ts_ext_btree_gist.bookings (id, room, during)
    values (103, 1, tsrange('2021-01-02 12:00', '2021-01-02 13:00'));   -- overlaps the row just inserted
    raise exception 'exclusion constraint should see a row inserted in this transaction';
  exception when exclusion_violation then null;
  end;
  begin
    update ts_ext_btree_gist.bookings set during = tsrange('2021-01-03 12:00', '2021-01-03 13:00') where id = 0;   -- id 0 is room 1; 2021-01-03 is room 1's second booking
    raise exception 'exclusion constraint should have rejected an update into an overlap';
  exception when exclusion_violation then null;
  end;
  delete from ts_ext_btree_gist.bookings where id = 0;
  insert into ts_ext_btree_gist.bookings (id, room, during)
  values (104, 1, tsrange('2021-01-01 12:00', '2021-01-01 13:00'));  -- the freed slot is usable again
  assert (select count(*) from ts_ext_btree_gist.bookings) = 32, '30 + 101 + 102 + 104 - 1 deleted = 32';
end $$;
rollback;

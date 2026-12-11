-- ext_btree_gin touch: writes through the existing GIN indexes (insert, update
-- of indexed columns, delete), checks that index-path and seq-scan lookups
-- both see the changes, then rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_btree_gin, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
begin
  insert into ts_ext_btree_gin.t (id, i4, i8, tx, tc, ts, tz, d, n, u, b, f8) values
    (1001, 999, 99999999999, 'new-row', 'new-row', '2030-06-15 12:00', '2030-06-15 12:00+00', '2030-06-15', 4242.5,
     '00000000-0000-0000-0000-000000000001', true, 1e6),
    (1002, -999, -99999999999, 'new-row-2', 'new-row-2', '1999-12-31 23:59', '1999-12-31 23:59+00', '1999-12-31', -4242.5,
     '00000000-0000-0000-0000-000000000002', false, -1e6);
  -- row 1 moves to a brand new value in every column; row 2's old values must vanish
  update ts_ext_btree_gin.t set i4 = 5000, i8 = 5000, tx = 'moved', tc = 'moved', ts = '2040-01-01', tz = '2040-01-01+00',
         d = '2040-01-01', n = 5000.125, u = '00000000-0000-0000-0000-000000000003', b = true, f8 = 5000.5 where id = 1;
  delete from ts_ext_btree_gin.t where id = 2;
  assert (select count(*) from ts_ext_btree_gin.t) = 401, '400 + 2 inserted - 1 deleted';

  for q in
    select * from (values
      ('inserted int4',      $q$i4 = 999$q$,                                          '{1001}'::bigint[]),
      ('inserted int4 neg',  $q$i4 < -500$q$,                                         '{1002}'),
      ('inserted int8',      $q$i8 > 90000000000$q$,                                  '{1001}'),
      ('inserted text',      $q$tx = 'new-row'$q$,                                    '{1001}'),
      ('inserted text C',    $q$tc >= 'new-row' and tc < 'o'$q$,                    '{1001,1002}'),
      ('inserted timestamp', $q$ts > '2030-01-01'$q$,                                 '{1,1001}'),
      ('inserted tz',        $q$tz < '2000-01-01+00'$q$,                              '{1002}'),
      ('inserted date',      $q$d = '2030-06-15'$q$,                                  '{1001}'),
      ('inserted numeric',   $q$n > 4000$q$,                                          '{1,1001}'),
      ('inserted uuid',      $q$u = '00000000-0000-0000-0000-000000000002'$q$,        '{1002}'),
      ('updated uuid',       $q$u = '00000000-0000-0000-0000-000000000003'$q$,        '{1}'),
      ('updated text',       $q$tc = 'moved'$q$,                                      '{1}'),
      ('updated float8',     $q$f8 > 1000$q$,                                         '{1,1001}'),
      ('old text is gone',   $q$tc = 'Alpha1' and id = 1$q$,                          '{}'),
      ('old int8 is gone',   $q$i8 = -3980000000$q$,                                  '{}'),
      ('deleted uuid gone',  $q$u = md5('btree_gin-2')::uuid$q$,                      '{}'),
      ('multi after update', $q$i4 = 5000 and tc = 'moved'$q$,                        '{1}'),
      ('multi old gone',     $q$i4 = -9 and tc = 'Alpha1'$q$,                         '{}')
    ) as v (label, pred, expected)
  loop
    sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_btree_gin.t where ' || q.pred;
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
end $$;
rollback;

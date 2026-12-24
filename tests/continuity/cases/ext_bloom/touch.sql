-- ext_bloom touch: writes through both bloom indexes (insert, update of
-- indexed columns, delete), checks index-path and seq-scan results agree and
-- see the changes, then rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_bloom, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
begin
  insert into ts_ext_bloom.t (id, a, b, c, d, e, f, s) values
    (5001, 70, 71, 72, 73, 74, 75, 'new-a'),
    (5002, 70, 71, 72, 73, 74, 75, 'new-b'),
    (5003, 70, 0, 0, 0, 0, 0, 'new-a');
  update ts_ext_bloom.t set a = 80, b = 81, c = 82, d = 83, e = 84, f = 85, s = 'moved' where id = 1;
  delete from ts_ext_bloom.t where id = 8;       -- a = 1, b = 8, c = 8, ...
  assert (select count(*) from ts_ext_bloom.t) = 3002, '3000 + 3 inserted - 1 deleted';

  for q in
    select * from (values
      ('inserted six ints',      $q$a = 70 and b = 71 and c = 72 and d = 73 and e = 74 and f = 75$q$, '{5001,5002}'::bigint[]),
      ('inserted with text',     $q$a = 70 and b = 71 and s = 'new-b'$q$,                            '{5002}'),
      ('inserted text only',     $q$s = 'new-a'$q$,                                                  '{5001,5003}'),
      ('inserted partial',       $q$a = 70 and b = 0$q$,                                             '{5003}'),
      ('updated row new values', $q$a = 80 and b = 81 and c = 82 and d = 83 and e = 84 and f = 85 and s = 'moved'$q$, '{1}'),
      ('updated row old values', $q$a = 1 and b = 1 and c = 1 and d = 1 and e = 1 and f = 1 and s = 'val-1'$q$, '{}'),
      ('deleted row',            $q$a = 1 and b = 8 and c = 8 and d = 8$q$,                          '{}'),
      ('deleted row text',       $q$id = 8 or (a = 1 and b = 8 and s = 'val-8')$q$,                  '{}')
    ) as v (label, pred, expected)
  loop
    sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_bloom.t where ' || q.pred;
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

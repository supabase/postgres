-- ext_rum touch: writes through all four RUM indexes (insert, update, delete),
-- checks that index-path lookups and ordered scans see the changes and match
-- sequential scans, then rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_rum, extensions, public;

do $$
declare
  q record;
  col text;
  sql text;
  a bigint[];
  b bigint[];
begin
  insert into ts_ext_rum.docs (id, body, t1, t2, t3, d, n)
  select id, body, to_tsvector('simple', body), to_tsvector('simple', body), to_tsvector('simple', body), d, n
  from (values
    (1001, 'zebra crossing near the red fox', timestamp '2020-02-01 00:00', 500),
    (1002, 'zebra', timestamp '2020-02-02 00:00', 501),
    (1003, 'red zebra fox', timestamp '2020-02-03 00:00', 502)) as v (id, body, d, n);
  -- 301 'red fox' becomes a document without the two words; 302 is deleted
  update ts_ext_rum.docs set body = 'blue giraffe', t1 = to_tsvector('simple', 'blue giraffe'),
         t2 = to_tsvector('simple', 'blue giraffe'), t3 = to_tsvector('simple', 'blue giraffe'),
         d = timestamp '2021-01-01 00:00', n = 777 where id = 301;
  delete from ts_ext_rum.docs where id = 302;
  assert (select count(*) from ts_ext_rum.docs) = 305, '303 + 3 inserted - 1 deleted = 305, got ' || (select count(*) from ts_ext_rum.docs);

  for q in
    select * from (values
      ('inserted term',    $q$to_tsquery('simple', 'zebra')$q$,              '{1001,1002,1003}'::bigint[]),
      ('inserted phrase',  $q$to_tsquery('simple', 'zebra <-> crossing')$q$, '{1001}'),
      ('adjacent phrase',  $q$to_tsquery('simple', 'red <-> zebra')$q$,      '{1003}'),
      ('updated away',     $q$to_tsquery('simple', 'giraffe')$q$,            '{301}'),
      ('deleted gone',     $q$to_tsquery('simple', 'quick <-> brown')$q$,    '{}')
    ) as v (label, tsq, expected)
  loop
    foreach col in array array['t1', 't2', 't3'] loop
      sql := format('select coalesce(array_agg(id order by id), ''{}'') from ts_ext_rum.docs where %I @@ %s', col, q.tsq);
      perform set_config('enable_seqscan', 'off', true);
      perform set_config('enable_indexscan', 'on', true);
      perform set_config('enable_bitmapscan', 'on', true);
      execute sql into b;
      perform set_config('enable_seqscan', 'on', true);
      perform set_config('enable_indexscan', 'off', true);
      perform set_config('enable_bitmapscan', 'off', true);
      execute sql into a;
      assert a = b, format('%s on %s: index scan %s differs from seq scan %s', q.label, col, b, a);
      assert b = q.expected, format('%s on %s: expected %s, got %s', q.label, col, q.expected, b);
    end loop;
  end loop;

  -- red & fox now matches 1001 and 1003 (new) and no longer 301 / 302
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  select array_agg(id order by id) into a from ts_ext_rum.docs where t1 @@ to_tsquery('simple', 'red & fox') and id > 300;
  assert a = '{303,1001,1003}',
         'red & fox among ids above 300 is 303, 1001, 1003, got ' || a::text;
  -- 1001 has red fox adjacent, 1003 has them two apart: 1001 ranks first
  select array_agg(id) into a from (
    select id from ts_ext_rum.docs where t1 @@ to_tsquery('simple', 'red & fox') and id > 300
    order by t1 <=> to_tsquery('simple', 'red & fox') limit 1) s;
  assert a = '{1001}', 'closest red/fox document after writes is 1001, got ' || a::text;
  -- addon ordering finds the new timestamps; integer ordering finds the new ints
  select array_agg(id) into a from (
    select id from ts_ext_rum.docs where t3 @@ to_tsquery('simple', 'zebra')
    order by d <=> timestamp '2020-02-02 00:00' limit 1) s;
  assert a = '{1002}', 'addon ordered scan finds 1002 first, got ' || a::text;
  select array_agg(id) into a from (select id from ts_ext_rum.docs order by n <=> 777 limit 1) s;
  assert a = '{301}', 'integer ordered scan finds updated n = 777, got ' || a::text;
  assert (select count(*) from ts_ext_rum.docs where n = 777) = 1, 'n = 777 via index';
  assert (select count(*) from ts_ext_rum.docs where n between 500 and 502) = 3, 'n between 500 and 502 via index';
end $$;
rollback;

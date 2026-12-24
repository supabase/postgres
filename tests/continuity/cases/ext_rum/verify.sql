-- ext_rum verify: read-only; fails unless populate's documents and setup's RUM
-- indexes are intact. Two kinds of check, each run with index paths only and
-- with sequential scan only, and required to agree:
--   * match queries (@@, phrase, boolean, numeric ops): sorted id arrays, which
--     must also equal a literal count;
--   * ordered queries (<=> ranking by position, by timestamp, by integer):
--     arrays of rounded distances for the first rows (ids are not compared
--     where distances tie).
-- Plans are never asserted.
begin transaction read only;
set local search_path = ts_ext_rum, extensions, public;

do $$
declare
  q record;
  col text;
  sql text;
  a bigint[];
  b bigint[];
  da numeric[];
  db numeric[];
begin
  assert (select count(*) from ts_ext_rum.docs) = 303, 'docs has 303 rows';
  assert (select body from ts_ext_rum.docs where id = 301) = 'red fox', 'row 301';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid
          where i.indrelid = 'ts_ext_rum.docs'::regclass and i.indisvalid and i.indisready
            and c.relname in ('docs_t1_rum', 'docs_t2_rum', 'docs_t3_rum', 'docs_n_rum')) = 4,
         'four RUM indexes are valid and ready';
  assert (select count(*) from pg_class c join pg_am am on am.oid = c.relam
          where c.relnamespace = 'ts_ext_rum'::regnamespace and c.relname like 'docs\_%\_rum' and am.amname = 'rum') = 4,
         'the four indexes use the rum access method';

  -- match queries on each tsvector column
  for q in
    select * from (values
      ('and',        $q$to_tsquery('simple', 'red & fox')$q$,            9),
      ('or',         $q$to_tsquery('simple', 'red | cat')$q$,            106),
      ('phrase',     $q$to_tsquery('simple', 'red <-> fox')$q$,          1),
      ('not',        $q$to_tsquery('simple', '!fox & dog')$q$,           49),
      ('one term',   $q$to_tsquery('simple', 'stone')$q$,                27),
      ('three and',  $q$to_tsquery('simple', 'blue & brave & over')$q$,  0)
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
      assert cardinality(a) = q.expected,
             format('%s on %s: expected %s rows, got %s', q.label, col, q.expected, cardinality(a));
    end loop;
  end loop;

  -- ordered queries: rounded distances of the first rows
  for q in
    select * from (values
      ('t1 positional rank',  $q$select round((t1 <=> to_tsquery('simple', 'red & fox'))::numeric, 3) from ts_ext_rum.docs where t1 @@ to_tsquery('simple', 'red & fox') order by t1 <=> to_tsquery('simple', 'red & fox') limit 9$q$),
      ('t2 hash rank',        $q$select round((t2 <=> to_tsquery('simple', 'red & fox'))::numeric, 3) from ts_ext_rum.docs where t2 @@ to_tsquery('simple', 'red & fox') order by t2 <=> to_tsquery('simple', 'red & fox') limit 9$q$),
      ('t3 addon by time',    $q$select round((d <=> timestamp '2020-01-05 00:00')::numeric, 0) from ts_ext_rum.docs where t3 @@ to_tsquery('simple', 'red') order by d <=> timestamp '2020-01-05 00:00' limit 8$q$),
      ('t3 addon, other term/target', $q$select round((d <=> timestamp '2020-01-07 12:00')::numeric, 0) from ts_ext_rum.docs where t3 @@ to_tsquery('simple', 'fox | dog') order by d <=> timestamp '2020-01-07 12:00' limit 8$q$),
      ('n distance',          $q$select (n <=> 50)::numeric from ts_ext_rum.docs order by n <=> 50 limit 12$q$)
    ) as v (label, sql)
  loop
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute 'select array_agg(x) from (' || q.sql || ') s (x)' into db;
    perform set_config('enable_seqscan', 'on', true);
    perform set_config('enable_indexscan', 'off', true);
    perform set_config('enable_bitmapscan', 'off', true);
    execute 'select array_agg(x) from (' || q.sql || ') s (x)' into da;
    assert da is not null and cardinality(da) > 0, q.label || ': returned no rows';
    assert da = db, format('%s: index distances %s differ from seq scan %s', q.label, db, da);
  end loop;

  -- positional info: the documents where red and fox are adjacent / near / far
  -- rank in that order, and the best match through the index is the adjacent one
  assert (select t1 <=> to_tsquery('simple', 'red & fox') from ts_ext_rum.docs where id = 301)
       < (select t1 <=> to_tsquery('simple', 'red & fox') from ts_ext_rum.docs where id = 302),
         'red fox ranks above red quick brown fox';
  assert (select t1 <=> to_tsquery('simple', 'red & fox') from ts_ext_rum.docs where id = 302)
       < (select t1 <=> to_tsquery('simple', 'red & fox') from ts_ext_rum.docs where id = 303),
         'red quick brown fox ranks above the long document';
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  select array_agg(id) into a from (
    select id from ts_ext_rum.docs where t1 @@ to_tsquery('simple', 'red & fox')
    order by t1 <=> to_tsquery('simple', 'red & fox') limit 2) s;
  assert a = '{301,302}', 'RUM ordered scan returns 301 then 302 first, got ' || a::text;
  assert (select n from ts_ext_rum.docs order by n <=> 50 limit 1) = 50, 'RUM ordered scan: nearest n to 50 is 50';

  -- integer / timestamp operator classes
  for q in
    select * from (values
      ('n eq',      'n', '= 7',  3),
      ('n lt',      'n', '< 5',  15),
      ('n between', 'n', 'between 20 and 25', 18),
      ('n ge',      'n', '>= 99', 6)
    ) as v (label, c, op, expected)
  loop
    sql := format('select coalesce(array_agg(id order by id), ''{}'') from ts_ext_rum.docs where %I %s', q.c, q.op);
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute sql into b;
    perform set_config('enable_seqscan', 'on', true);
    perform set_config('enable_indexscan', 'off', true);
    perform set_config('enable_bitmapscan', 'off', true);
    execute sql into a;
    assert a = b, format('%s: index scan %s differs from seq scan %s', q.label, b, a);
    assert cardinality(a) = q.expected, format('%s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;
end $$;

commit;

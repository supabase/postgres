-- ext_btree_gist verify: read-only; fails unless populate's rows, setup's GiST
-- indexes and the bookings exclusion constraint are intact. Three families of
-- checks, each run with index paths only and again with sequential scan only,
-- and required to agree:
--   * scalar predicates (=, <, >, ranges, <>) on every supported type, with a
--     literal row count;
--   * nearest-neighbour ordering (<-> on int/float/date/timestamp): the
--     distances of the first 10 rows (ids are not compared, ties are possible);
--   * range overlap/containment on the exclusion-constraint index.
-- Text under the database default collation is only compared across scans (never to a
-- literal: the count depends on the collation); literal counts use column tc (COLLATE "C").
-- Plans are never asserted.
begin transaction read only;
set local search_path = ts_ext_btree_gist, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
  da numeric[];
  db numeric[];
begin
  assert (select count(*) from ts_ext_btree_gist.t) = 400, 't has 400 rows';
  assert (select count(*) from ts_ext_btree_gist.bookings) = 30, 'bookings has 30 rows';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam
          where i.indrelid = 'ts_ext_btree_gist.t'::regclass and i.indisvalid and i.indisready and am.amname = 'gist') = 12,
         'twelve GiST indexes are valid and ready';
  assert (select count(*) from pg_constraint where conrelid = 'ts_ext_btree_gist.bookings'::regclass
            and contype = 'x' and conname = 'bookings_no_overlap') = 1, 'the exclusion constraint exists';
  assert (select count(*) from pg_index where indexrelid = 'ts_ext_btree_gist.bookings_no_overlap'::regclass
            and indisexclusion and indisvalid and indisready) = 1, 'the exclusion index is valid';
  assert (select u from ts_ext_btree_gist.t where id = 77) = md5('btree_gist-77')::uuid, 'uuid of row 77';

  for q in
    select * from (values
      ('int4 eq', $q$i4 = 5$q$, 8),
      ('int4 lt', $q$i4 < -5$q$, 40),
      ('int4 le', $q$i4 <= -8$q$, 24),
      ('int4 gt', $q$i4 > 35$q$, 32),
      ('int4 ge', $q$i4 >= 38$q$, 16),
      ('int4 range', $q$i4 > 10 and i4 < 15$q$, 32),
      ('int4 between', $q$i4 between -3 and 3$q$, 56),
      ('int8 eq', $q$i8 = 20000000$q$, 1),
      ('int8 lt', $q$i8 < -3900000000$q$, 4),
      ('int8 gt', $q$i8 >= 3900000000$q$, 6),
      ('int8 range', $q$i8 between -100000000 and 100000000$q$, 11),
      ('text eq (default collation)', $q$tx = 'alpha1'$q$, 5),
      ('text eq other case', $q$tx = 'Alpha2'$q$, 5),
      ('text C eq', $q$tc = 'bravo3'$q$, 5),
      ('text C lt', $q$tc < 'B'$q$, 68),
      ('text C ge', $q$tc >= 'z'$q$, 99),
      ('text C range', $q$tc >= 'Alpha' and tc < 'Bravo'$q$, 34),
      ('text C accent', $q$tc > 'zulu'$q$, 99),
      ('timestamp eq', $q$ts = timestamp '2021-01-01 00:00:00' + 10 * interval '97 minutes'$q$, 1),
      ('timestamp lt', $q$ts < '2021-01-02'$q$, 14),
      ('timestamp ge', $q$ts >= '2021-01-25 12:00'$q$, 37),
      ('timestamp range', $q$ts > '2021-01-10' and ts <= '2021-01-12'$q$, 30),
      ('timestamptz eq', $q$tz = timestamptz '2021-01-01 00:00:00+00' + 40 * interval '3 hours'$q$, 1),
      ('timestamptz lt', $q$tz < '2021-01-03 00:00:00+00'$q$, 15),
      ('timestamptz range', $q$tz >= '2021-01-20 00:00:00+00' and tz < '2021-01-22 00:00:00+00'$q$, 16),
      ('date eq', $q$d = '2020-02-10'$q$, 4),
      ('date lt', $q$d < '2020-01-10'$q$, 36),
      ('date ge', $q$d >= '2020-04-01'$q$, 36),
      ('date range', $q$d > '2020-02-01' and d <= '2020-02-05'$q$, 16),
      ('numeric eq', $q$n = -45.375$q$, 1),
      ('numeric lt', $q$n < -45$q$, 15),
      ('numeric ge', $q$n >= 70$q$, 17),
      ('numeric range', $q$n > 0 and n < 3$q$, 7),
      ('uuid eq', $q$u = md5('btree_gist-77')::uuid$q$, 1),
      ('uuid miss', $q$u = md5('btree_gist-9999')::uuid$q$, 0),
      ('bool true', $q$b = true$q$, 133),
      ('bool false', $q$b = false$q$, 267),
      ('bool not', $q$not b$q$, 267),
      ('float8 eq', $q$f8 = 1.25$q$, 10),
      ('float8 lt', $q$f8 < -24$q$, 9),
      ('float8 ge', $q$f8 >= 23.75$q$, 18),
      ('float8 range', $q$f8 > -1 and f8 < 1$q$, 10),
      ('multi eq', $q$i4 = 7 and tc = 'charlie3'$q$, 1),
      ('multi range', $q$i4 between 0 and 5 and tc >= 'a' and tc < 'b'$q$, 5),
      ('multi text only', $q$tc = 'charlie4'$q$, 5),
      ('text default range', $q$tx > 'b' and tx < 'c'$q$, null),
      ('text default lt', $q$tx < 'bravo'$q$, null),
      ('text C range b-c', $q$tc > 'b' and tc < 'c'$q$, 34),
      ('text C lt bravo', $q$tc < 'bravo'$q$, 234),
      ('int4 not equal', $q$i4 <> 5$q$, 392),
      ('text C not equal', $q$tc <> 'alpha1'$q$, 395),
      ('date not equal', $q$d <> '2020-02-10'$q$, 396),
      ('bool not equal', $q$b <> true$q$, 267),
      ('multi not equal', $q$i4 = 7 and tc <> 'charlie3'$q$, 7)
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
    -- expected is null for text under the database default collation: the count
    -- depends on the collation, so only index-vs-seq-scan agreement is asserted.
    assert q.expected is null or cardinality(a) = q.expected,
           format('%s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;

  -- bookings: the exclusion-constraint index answers range queries
  for q in
    select * from (values
      ('room overlap', $q$room = 2 and during && tsrange('2021-01-05', '2021-01-09')$q$, 2),
      ('point in range', $q$during @> timestamp '2021-01-03 12:00'$q$, 3),
      ('room only', $q$room = 3$q$, 10),
      ('adjacent not overlapping', $q$room = 1 and during && tsrange('2021-01-02', '2021-01-03')$q$, 0),
      ('range within', $q$during <@ tsrange('2021-01-01', '2021-01-08')$q$, 12),
      ('gap between bookings', $q$room = 1 and during && tsrange('2021-01-02 00:00', '2021-01-02 23:59')$q$, 0)
    ) as v (label, pred, expected)
  loop
    sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_btree_gist.bookings where ' || q.pred;
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute sql into b;
    perform set_config('enable_seqscan', 'on', true);
    perform set_config('enable_indexscan', 'off', true);
    perform set_config('enable_bitmapscan', 'off', true);
    execute sql into a;
    assert a = b, format('bookings %s: index scan %s differs from seq scan %s', q.label, b, a);
    assert cardinality(a) = q.expected,
           format('bookings %s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;

  -- nearest neighbour: distances of the 10 nearest rows
  for q in
    select * from (values
      ('int4 <->', $q$select (i4 <-> 17)::numeric from ts_ext_btree_gist.t order by i4 <-> 17 limit 10$q$),
      ('int8 <->', $q$select (i8 <-> 12345678)::numeric from ts_ext_btree_gist.t order by i8 <-> 12345678 limit 10$q$),
      ('float8 <->', $q$select round((f8 <-> 2.0)::numeric, 3) from ts_ext_btree_gist.t order by f8 <-> 2.0 limit 10$q$),
      ('date <->', $q$select (d <-> date '2020-02-14')::numeric from ts_ext_btree_gist.t order by d <-> date '2020-02-14' limit 10$q$),
      ('timestamp <->', $q$select extract(epoch from (ts <-> timestamp '2021-01-10 12:00'))::numeric from ts_ext_btree_gist.t order by ts <-> timestamp '2021-01-10 12:00' limit 10$q$),
      ('timestamptz <->', $q$select extract(epoch from (tz <-> timestamptz '2021-01-10 12:00+00'))::numeric from ts_ext_btree_gist.t order by tz <-> timestamptz '2021-01-10 12:00+00' limit 10$q$),
      ('int4 <-> negative target', $q$select (i4 <-> -9)::numeric from ts_ext_btree_gist.t order by i4 <-> -9 limit 10$q$)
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
    assert cardinality(da) = 10, q.label || ': expected 10 neighbours';
    assert da = db, format('%s: index distances %s differ from seq scan %s', q.label, db, da);
  end loop;

  -- literal nearest neighbours on a scalar: row ids with i4 closest to 17.
  -- i4 = id % 50 - 10, so i4 = 17 is id % 50 = 27: eight rows at distance 0.
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  select array_agg(i4 order by i4) into da from (select i4::numeric from ts_ext_btree_gist.t order by i4 <-> 17 limit 8) s;
  assert da = '{17,17,17,17,17,17,17,17}', 'the 8 nearest to 17 are all 17, got ' || da::text;
end $$;

commit;

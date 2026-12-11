-- ext_btree_gin verify: read-only; fails unless populate's rows and every GIN
-- index from setup are intact. Each predicate runs with index paths only and
-- with sequential scan only; the id sets must be equal and the count must match
-- a literal. Text under the database default collation is compared for
-- equality across scans, never against a literal (null expected); literal counts use tc (COLLATE "C"). Plans are never asserted.
begin transaction read only;
set local search_path = ts_ext_btree_gin, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
begin
  assert (select count(*) from ts_ext_btree_gin.t) = 400, 't has 400 rows';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam
          where i.indrelid = 'ts_ext_btree_gin.t'::regclass and i.indisvalid and i.indisready and am.amname = 'gin') = 12,
         'twelve GIN indexes are valid and ready';
  assert (select u from ts_ext_btree_gin.t where id = 77) = md5('btree_gin-77')::uuid, 'uuid of row 77';
  assert (select tc from ts_ext_btree_gin.t where id = 8) = 'Echo1', 'row 8';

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
      ('uuid eq', $q$u = md5('btree_gin-77')::uuid$q$, 1),
      ('uuid miss', $q$u = md5('btree_gin-9999')::uuid$q$, 0),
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
      ('text C lt bravo', $q$tc < 'bravo'$q$, 234)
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
    -- expected is null for text under the database default collation: the count
    -- depends on the collation, so only index-vs-seq-scan agreement is asserted.
    assert q.expected is null or cardinality(a) = q.expected,
           format('%s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;
end $$;

commit;

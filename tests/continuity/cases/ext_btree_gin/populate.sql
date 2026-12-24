-- ext_btree_gin populate: 400 deterministic rows. Every column is a pure
-- function of id (no randomness): i4 = id % 50 - 10 (includes negatives and
-- many duplicates), i8 spans past int4 range, tx/tc are strings that sort
-- differently by case and accent, ts/tz/d step through fixed dates (tz is
-- always UTC-pinned), n has fractional values, u is derived from md5(id), b is
-- id % 3 = 0, f8 includes negative values and fractions.
insert into ts_ext_btree_gin.t (id, i4, i8, tx, tc, ts, tz, d, n, u, b, f8)
select i,
  i % 50 - 10,
  (i::bigint - 200) * 20000000,
  (array['alpha', 'Alpha', 'ALPHA', 'bravo', 'Bravo', 'charlie', 'Charlie', 'écho', 'Echo', 'zulu', 'Zulu', 'ångström'])[i % 12 + 1] || (i % 7),
  (array['alpha', 'Alpha', 'ALPHA', 'bravo', 'Bravo', 'charlie', 'Charlie', 'écho', 'Echo', 'zulu', 'Zulu', 'ångström'])[i % 12 + 1] || (i % 7),
  timestamp '2021-01-01 00:00:00' + i * interval '97 minutes',
  timestamptz '2021-01-01 00:00:00+00' + i * interval '3 hours',
  date '2020-01-01' + (i % 100),
  ((i * 37) % 1000)::numeric / 8 - 50,
  md5('btree_gin-' || i)::uuid,
  i % 3 = 0,
  (i % 41 - 20) * 1.25
from generate_series(1, 400) as s (i);

-- ext_btree_gist populate: 400 deterministic rows (same shape as ext_btree_gin:
-- every column a pure function of id, md5 seed 'btree_gist-') and 30 bookings,
-- ten per room, one day long every other day starting 2021-01-01, so no two
-- bookings in a room overlap but ranges in different rooms do.
insert into ts_ext_btree_gist.t (id, i4, i8, tx, tc, ts, tz, d, n, u, b, f8)
select i,
  i % 50 - 10,
  (i::bigint - 200) * 20000000,
  (array['alpha', 'Alpha', 'ALPHA', 'bravo', 'Bravo', 'charlie', 'Charlie', 'écho', 'Echo', 'zulu', 'Zulu', 'ångström'])[i % 12 + 1] || (i % 7),
  (array['alpha', 'Alpha', 'ALPHA', 'bravo', 'Bravo', 'charlie', 'Charlie', 'écho', 'Echo', 'zulu', 'Zulu', 'ångström'])[i % 12 + 1] || (i % 7),
  timestamp '2021-01-01 00:00:00' + i * interval '97 minutes',
  timestamptz '2021-01-01 00:00:00+00' + i * interval '3 hours',
  date '2020-01-01' + (i % 100),
  ((i * 37) % 1000)::numeric / 8 - 50,
  md5('btree_gist-' || i)::uuid,
  i % 3 = 0,
  (i % 41 - 20) * 1.25
from generate_series(1, 400) as s (i);

insert into ts_ext_btree_gist.bookings (id, room, during)
select i, i % 3 + 1,
  tsrange(timestamp '2021-01-01' + (i / 3) * interval '2 days',
          timestamp '2021-01-01' + (i / 3) * interval '2 days' + interval '1 day')
from generate_series(0, 29) as s (i);

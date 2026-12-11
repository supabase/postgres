-- ext_rum populate: 300 deterministic documents built from a fixed vocabulary
-- ('simple' text search configuration, so no stemmer or stop-word list can
-- change a result), plus three hand-written documents (ids 301-303) in which
-- 'red' and 'fox' sit at different distances from each other. d is a fixed
-- timestamp per id (one per hour from 2020-01-01); n = id * 3 % 101.
insert into ts_ext_rum.docs (id, body, t1, t2, t3, d, n)
select id, body, to_tsvector('simple', body), to_tsvector('simple', body), to_tsvector('simple', body),
       timestamp '2020-01-01 00:00:00' + id * interval '1 hour', (id * 3) % 101
from (
  select i as id,
    (array['red', 'green', 'blue', 'fox', 'dog', 'cat', 'bird', 'river', 'mountain', 'forest'])[i % 10 + 1]
    || ' ' || (array['quick', 'slow', 'lazy', 'brave', 'quiet'])[i % 5 + 1]
    || ' ' || (array['jumps', 'sleeps', 'runs', 'sings'])[i % 4 + 1]
    || ' ' || (array['over', 'under', 'near', 'beyond', 'inside', 'behind', 'above'])[i % 7 + 1]
    || ' ' || (array['red', 'green', 'blue', 'fox', 'dog', 'cat', 'bird', 'river', 'mountain', 'forest', 'stone'])[i % 11 + 1] as body
  from generate_series(1, 300) as s (i)
  union all select 301, 'red fox'
  union all select 302, 'red quick brown fox'
  union all select 303, 'red and green and blue and yellow and orange and grey and brown and white fox'
) docs;

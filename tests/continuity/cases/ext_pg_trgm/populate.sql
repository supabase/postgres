-- ext_pg_trgm populate: 260 deterministic strings. Rows 1-240 cycle through 24
-- words (mixed case, accents, CJK, near-misses of each other) with a numeric
-- suffix from the second cycle on ("Postgres_1"); rows 241-260 are phrases.
-- g and s hold the same value.
insert into ts_ext_pg_trgm.words (id, g, s)
select id, v, v
from (
  select i as id,
    (array['Postgres', 'postgresql', 'PostGIS', 'pgvector', 'Supabase', 'supabase',
           'Superbase', 'database', 'Databases', 'datum', 'café', 'Café',
           'cafe', 'naïve', 'Zürich', 'zurich', 'Ωmega', '日本語',
           '東京', 'toky', 'tokyo', 'Tokio', 'kitten', 'sitting'])[(i - 1) % 24 + 1]
    || case when i > 24 then '_' || ((i - 1) / 24) else '' end as v
  from generate_series(1, 240) as s (i)
  union all
  select 240 + n, p
  from unnest(array[
    'the quick brown fox', 'a quick brown dog', 'quick fox jumps', 'lazy brown dog sleeps',
    'the lazy dog', 'slow brown fox', 'quickly running fox', 'fox and hound',
    'quick', 'brown', 'the quiet brown mouse', 'quick brown',
    'row level security policy', 'logical replication slot', 'write ahead log', 'vacuum full analyze',
    'index only scan', 'bitmap heap scan', 'nested loop join', 'hash join build side'
  ]) with ordinality as u (p, n)
) as q;

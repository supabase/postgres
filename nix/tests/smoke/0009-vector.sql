-- pgvector Smoke Test
-- Validates the vector extension builds, loads, and exercises:
--   * vector / halfvec / sparsevec / bit types
--     (halfvec + sparsevec added in 0.7.0)
--   * distance operators: <-> (L2), <#> (neg inner product),
--     <=> (cosine), <+> (L1, 0.7.0+)
--   * binary vector operators: <~> (hamming), <%> (jaccard) (0.7.0+)
--   * IVFFlat and HNSW indexes
--   * iterative index scans (0.8.0+)
--   * aggregates, casting, normalization, subvector

begin;

set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(20);

set session authorization postgres;

create extension vector;

-- Version (hosted check prints extversion at the top)
select ok(
  string_to_array(
    (select extversion from pg_extension where extname = 'vector'),
    '.'
  )::int[] >= array[0, 8, 0],
  'pgvector >= 0.8.0 (halfvec, sparsevec, iterative scans)'
);

-- =============================================================================
-- 1. Base table: fixed 10x10x10 grid (hosted check: 10k random 3-D vectors)
-- =============================================================================

-- 1000 points on a 10 x 10 x 10 grid: id = x + 10 * y + 100 * z. The query point
-- [4.1,4.2,4.3] has the unambiguous nearest neighbours (4,4,4) = 444,
-- then (4,4,5) = 544, then (4,5,4) = 454.
create table vec_items (
  id int primary key,
  embedding vector (3),
  half_embedding halfvec (3)
) using heap;

insert into vec_items
select
  i,
  array[i % 10, (i / 10) % 10, i / 100]::vector,
  array[i % 10, (i / 10) % 10, i / 100]::halfvec
from generate_series(0, 999) as s (i);

-- The sparsevec and bit values used in sections 3 and 4, stored in a table so
-- those operators also run on values read back from storage.
create table stored_vals (
  sparse_a sparsevec (4),
  sparse_b sparsevec (4),
  hamming_a bit (5),
  hamming_b bit (5),
  jaccard_a bit (4),
  jaccard_b bit (4)
);

insert into stored_vals values
  ('{1:1,3:3}/4', '{1:4,2:6,3:3}/4', B'10110', B'11100', B'1100', B'1010');

-- EXPLAIN output as a single text value, to check which index the plan uses.
create function pg_temp.plan_of(q text) returns text
language plpgsql as $$
declare
  line text;
  result text := '';
begin
  for line in execute 'explain (costs off) ' || q loop
    result := result || line || E'\n';
  end loop;
  return result;
end;
$$;

-- =============================================================================
-- 2. Distance operators on plain vector
-- =============================================================================

-- Distances between [1,2,3] and [4,6,3] (L2 = sqrt(9 + 16 + 0)).
-- Reported as: L2, negative inner product, cosine (6 dp), L1.
select is(
  concat_ws(
    ' ',
    '[1,2,3]'::vector <-> '[4,6,3]',
    '[1,2,3]'::vector <#> '[4,6,3]',
    round(('[1,2,3]'::vector <=> '[4,6,3]')::numeric, 6),
    '[1,2,3]'::vector <+> '[4,6,3]'
  ),
  '5 -25 0.144518 7',
  'vector distances: <-> <#> <=> <+>'
);

-- =============================================================================
-- 3. halfvec + sparsevec distance ops (0.7.0+)
-- =============================================================================

select is(
  concat_ws(
    ' ',
    '[1,2,3]'::halfvec <-> '[4,6,3]',
    '[1,2,3]'::halfvec <#> '[4,6,3]',
    round(('[1,2,3]'::halfvec <=> '[4,6,3]')::numeric, 6),
    '[1,2,3]'::halfvec <+> '[4,6,3]'
  ),
  '5 -25 0.144518 7',
  'halfvec distances: <-> <#> <=> <+>'
);

select is(
  concat_ws(
    ' ',
    round(('{1:1,3:3}/4'::sparsevec <-> '{1:4,2:6,3:3}/4')::numeric, 6),
    '{1:1,3:3}/4'::sparsevec <#> '{1:4,2:6,3:3}/4',
    round(('{1:1,3:3}/4'::sparsevec <=> '{1:4,2:6,3:3}/4')::numeric, 6),
    '{1:1,3:3}/4'::sparsevec <+> '{1:4,2:6,3:3}/4'
  ),
  '6.708204 -13 0.473645 9',
  'sparsevec distances: <-> <#> <=> <+>'
);

select is(
  (select concat_ws(
     ' ',
     round((sparse_a <-> sparse_b)::numeric, 6),
     sparse_a <#> sparse_b,
     round((sparse_a <=> sparse_b)::numeric, 6),
     sparse_a <+> sparse_b
   ) from stored_vals),
  '6.708204 -13 0.473645 9',
  'sparsevec distances on stored values match the literals'
);

-- =============================================================================
-- 4. Binary vector operators (0.7.0+)
-- =============================================================================

-- Hamming 10110 vs 11100 = 2; Jaccard 1100 vs 1010 = 1 - 1/3.
select is(
  concat_ws(
    ' ',
    B'10110' <~> B'11100',
    round((B'1100' <%> B'1010')::numeric, 6)
  ),
  '2 0.666667',
  'bit distances: <~> hamming, <%> jaccard'
);

select is(
  (select concat_ws(
     ' ',
     hamming_a <~> hamming_b,
     round((jaccard_a <%> jaccard_b)::numeric, 6)
   ) from stored_vals),
  '2 0.666667',
  'bit distances on stored values match the literals'
);

-- =============================================================================
-- 5. IVFFlat index (vector)
-- =============================================================================

set local enable_seqscan = off;
set local enable_bitmapscan = off;

-- IVFFlat. probes = lists makes the scan exhaustive, so the result is exact.
create index idx_vec_ivfflat on vec_items using ivfflat (embedding vector_l2_ops) with (lists = 10);
analyze vec_items;
set local ivfflat.probes = 10;

select ok(
  pg_temp.plan_of($$select id from vec_items order by embedding <-> '[4.1,4.2,4.3]' limit 3$$) ~ 'idx_vec_ivfflat',
  'IVFFlat index is used for nearest-neighbour search'
);
select is(
  (select array_agg(id order by d) from (
    select id, embedding <-> '[4.1,4.2,4.3]' as d from vec_items
    order by embedding <-> '[4.1,4.2,4.3]' limit 3
  ) t),
  array[444, 544, 454],
  'IVFFlat returns the correct nearest neighbours'
);
drop index idx_vec_ivfflat;


-- =============================================================================
-- 6. HNSW index (vector) + iterative scans (0.8.0+)
-- =============================================================================

-- HNSW
create index idx_vec_hnsw on vec_items using hnsw (embedding vector_l2_ops) with (m = 16, ef_construction = 64);
analyze vec_items;

select ok(
  pg_temp.plan_of($$select id from vec_items order by embedding <-> '[4.1,4.2,4.3]' limit 3$$) ~ 'idx_vec_hnsw',
  'HNSW index is used for nearest-neighbour search'
);
select is(
  (select array_agg(id order by d) from (
    select id, embedding <-> '[4.1,4.2,4.3]' as d from vec_items
    order by embedding <-> '[4.1,4.2,4.3]' limit 3
  ) t),
  array[444, 544, 454],
  'HNSW returns the correct nearest neighbours'
);
drop index idx_vec_hnsw;

-- Iterative scans (hosted check runs strict_order but asserts nothing).
-- 3000 pseudo-random (md5-derived, hence fixed) points; grp = 0 matches 2% of
-- them (60 rows), independently of position. An HNSW scan visits ef_search = 40
-- candidates and then applies the filter, so it yields about one match.
create table iter_items (
  id int primary key,
  grp int not null,
  embedding vector (3)
) using heap;

insert into iter_items
select
  i,
  i % 50,
  array[
    ('x' || substr(md5('a' || i), 1, 6))::bit(28)::int % 1000 / 100.0,
    ('x' || substr(md5('b' || i), 1, 6))::bit(28)::int % 1000 / 100.0,
    ('x' || substr(md5('c' || i), 1, 6))::bit(28)::int % 1000 / 100.0
  ]::vector
from generate_series(1, 3000) as s (i);

create index idx_iter_hnsw on iter_items using hnsw (embedding vector_l2_ops) with (m = 16, ef_construction = 64);
analyze iter_items;

set local hnsw.ef_search = 40;

set local hnsw.iterative_scan = off;
select cmp_ok(
  (select count(*) from (
    select id from iter_items where grp = 0 order by embedding <-> '[5,5,5]' limit 5
  ) t),
  '<',
  5::bigint,
  'without iterative scan the filtered HNSW query returns fewer than LIMIT rows'
);

set local hnsw.iterative_scan = strict_order;
select is(
  (select count(*) from (
    select id from iter_items where grp = 0 order by embedding <-> '[5,5,5]' limit 5
  ) t),
  5::bigint,
  'strict_order iterative scan returns LIMIT filtered rows'
);
select ok(
  pg_temp.plan_of($$select id from iter_items where grp = 0 order by embedding <-> '[5,5,5]' limit 5$$) ~ 'idx_iter_hnsw',
  'the iterative scan uses the HNSW index'
);

-- Reset HNSW settings to their defaults so section 7 runs without iterative scan.
reset hnsw.iterative_scan;
reset hnsw.ef_search;

-- =============================================================================
-- 7. HNSW on halfvec (0.7.0+)
-- =============================================================================

create index idx_half_hnsw on vec_items using hnsw (half_embedding halfvec_l2_ops) with (m = 16, ef_construction = 64);
analyze vec_items;

select ok(
  pg_temp.plan_of($$select id from vec_items order by half_embedding <-> '[4.1,4.2,4.3]'::halfvec limit 3$$) ~ 'idx_half_hnsw',
  'halfvec HNSW index is used for nearest-neighbour search'
);
select is(
  (select array_agg(id order by d) from (
    select id, half_embedding <-> '[4.1,4.2,4.3]'::halfvec as d from vec_items
    order by half_embedding <-> '[4.1,4.2,4.3]'::halfvec limit 3
  ) t),
  array[444, 544, 454],
  'halfvec HNSW returns the correct nearest neighbours'
);
drop index idx_half_hnsw;

-- =============================================================================
-- 8. Aggregates, utility functions, casts
-- =============================================================================

reset enable_seqscan;
reset enable_bitmapscan;

select is(
  concat_ws(
    ' ',
    vector_norm('[3,4]'),
    l2_normalize('[3,4,0]'::vector),
    subvector('[1,2,3,4,5]'::vector, 2, 3),
    vector_dims('[1,2,3,4,5]'::vector),
    vector_dims('[1,2]'::halfvec),
    binary_quantize('[1,-1,0.5]'::vector)
  ),
  '5 [0.6,0.8,0] [2,3,4] 5 2 101',
  'vector_norm, l2_normalize, subvector, vector_dims (vector and halfvec), binary_quantize'
);

select is(
  (select concat_ws(' ', avg(v), sum(v)) from (values ('[1,2,3]'::vector), ('[3,4,5]'), ('[5,6,7]')) t (v)),
  '[3,4,5] [9,12,15]',
  'avg and sum of vectors'
);

select is(
  (select concat_ws(' ', avg(v), sum(v)) from (values ('[1,2,3]'::halfvec), ('[3,4,5]'), ('[5,6,7]')) t (v)),
  '[3,4,5] [9,12,15]',
  'avg and sum of halfvecs'
);

select is(
  concat_ws(
    ' ',
    '[1,2,3]'::vector::halfvec,
    '[1,2,3]'::vector::halfvec::vector,
    '[1,2,3]'::vector::real[],
    '{1,2,3}'::real[]::vector,
    '{1,2,3}'::int[]::vector,
    '[0,1.5,0]'::vector::sparsevec,
    '{2:1.5}/3'::sparsevec::vector
  ),
  '[1,2,3] [1,2,3] {1,2,3} [1,2,3] [1,2,3] {2:1.5}/3 [0,1.5,0]',
  'casts between vector, halfvec, sparsevec, real[] and int[]'
);

select * from finish();

rollback;


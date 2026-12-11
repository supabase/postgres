-- PGroonga full-text search

begin;

set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(26);

set session authorization postgres;

create extension pgroonga;

create table docs (
  id int primary key,
  title text not null,
  body text not null
);

insert into docs values
  (1, 'PostgreSQL tuning', 'How to tune PostgreSQL performance and indexes'),
  (2, 'Vector search', 'Embeddings and nearest neighbour search in PostgreSQL'),
  (3, 'Cooking pasta', 'Boil water, add salt, cook the pasta'),
  (4, 'Index strategies', 'Choosing indexes for performance tuning'),
  (5, 'Full text search', 'PGroonga adds fast full text search to PostgreSQL'),
  (6, '日本語の全文検索', '日本語のテキストを検索する');

create index idx_docs_pgroonga on docs using pgroonga (
  title pgroonga_text_full_text_search_ops_v2,
  body pgroonga_text_full_text_search_ops_v2
);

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

set local enable_seqscan = off;
set local enable_bitmapscan = off;

select ok(
  pg_temp.plan_of($$select id from docs where title &@~ 'search'$$) ~ 'idx_docs_pgroonga',
  'a title query uses the pgroonga index'
);
select ok(
  pg_temp.plan_of($$select id from docs where body &@~ 'tuning'$$) ~ 'idx_docs_pgroonga',
  'a body query uses the same multi-column pgroonga index'
);

select is(
  (select array_agg(id order by id) from docs where title &@~ 'search'),
  array[2, 5],
  'single term in title'
);
-- Document 1 only has "tune", not "tuning": no stemming.
select is(
  (select array_agg(id order by id) from docs where body &@~ 'tuning'),
  array[4],
  'single term in body'
);
select is(
  (select array_agg(id order by id) from docs where body &@~ 'PostgreSQL performance'),
  array[1],
  'multi-term query requires all terms'
);
select is(
  (select array_agg(id order by id) from docs where body &@~ 'pasta OR embeddings'),
  array[2, 3],
  'OR query'
);
select is(
  (select array_agg(id order by id) from docs where body &@~ '"full text"'),
  array[5],
  'quoted phrase query'
);
select is(
  (select array_agg(id order by id) from docs where body &@~ 'PostgreSQL -performance'),
  array[2, 5],
  'exclusion query'
);
select is(
  (select array_agg(id order by id) from docs where body &@~ 'POSTGRESQL'),
  array[1, 2, 5],
  'matching is case-insensitive'
);
select is(
  (select array_agg(id order by id) from docs where title &@~ '全文検索' or body &@~ '検索'),
  array[6],
  'Japanese text is searchable'
);

-- pgroonga_score(tableoid, ctid) needs real heap ctids. OrioleDB tables are
-- index-bridged and have none (reading the score fails with "could not read
-- blocks"), so this check is skipped when the table is an OrioleDB one.
select
  (select a.amname from pg_class c join pg_am a on a.oid = c.relam where c.oid = 'docs'::regclass) = 'orioledb'
  as docs_is_orioledb \gset

\if :docs_is_orioledb
  select skip('pgroonga_score cannot be used on OrioleDB tables (no heap ctid)', 1);
\else
  -- Document 4 matches both terms, document 1 only one: higher score first.
  select is(
    (select array_agg(id || ':' || round(score)::int order by score desc, id)
     from (
       select id, pgroonga_score(tableoid, ctid) as score
       from docs where body &@~ 'indexes OR tuning'
     ) t),
    array['4:2', '1:1'],
    'pgroonga_score ranks the document matching more terms first'
  );
\endif

select is(
  pgroonga_highlight_html(
    'PostgreSQL tuning', pgroonga_query_extract_keywords('postgresql tuning')
  ),
  '<span class="keyword">PostgreSQL</span> <span class="keyword">tuning</span>',
  'pgroonga_highlight_html marks every extracted keyword'
);
select is(
  (select array_agg(pgroonga_highlight_html(title, pgroonga_query_extract_keywords('search OR tuning')) order by id)
   from docs where title &@~ 'search OR tuning'),
  array[
    'PostgreSQL <span class="keyword">tuning</span>',
    'Vector <span class="keyword">search</span>',
    'Full text <span class="keyword">search</span>'
  ],
  'highlighting matched rows from an indexed query'
);
select is(
  pgroonga_query_extract_keywords('tuning OR pasta -salt "full text"'),
  array['full text', 'pasta', 'tuning'],
  'pgroonga_query_extract_keywords ignores operators and excluded terms'
);

-- The index follows DML.
insert into docs values (7, 'Zebra facts', 'A zebra has stripes');
select is(
  (select array_agg(id) from docs where body &@~ 'zebra'),
  array[7],
  'a newly inserted row is found through the index'
);
delete from docs where id = 7;
select is(
  (select count(*) from docs where body &@~ 'zebra'),
  0::bigint,
  'a deleted row is no longer found'
);

-- Insert 50K rows with varied text content
-- Generate pseudo-realistic text by combining word pools
CREATE TABLE IF NOT EXISTS fts_documents (
    id serial PRIMARY KEY,
    title text NOT NULL,
    body text NOT NULL,
    category text,
    created_at timestamptz DEFAULT now()
);

INSERT INTO fts_documents (title, body, category)
SELECT
    'Document ' || i || ': '
    || (
        ARRAY[
            'Introduction to',
            'Advanced',
            'Practical Guide for',
            'Understanding',
            'Deep Dive into'
        ]
    )[1 + (i % 5)]
    || ' '
    || (ARRAY[
        'Database', 'PostgreSQL', 'Supabase',
        'Application', 'System'
    ])[1 + (i % 5)]
    || ' '
    || (
        ARRAY[
            'Design', 'Performance', 'Security',
            'Optimization', 'Architecture'
        ]
    )[1 + ((i / 5) % 5)] AS title,

    'This document covers '
    || (
        ARRAY[
            'performance tuning',
            'database optimization',
            'query planning',
            'index strategies',
            'data modeling'
        ]
    )[1 + (i % 5)]
    || ' techniques for modern applications. '
    || 'Topics include '
    || (
        ARRAY[
            'PostgreSQL internals',
            'connection pooling',
            'replication setup',
            'backup strategies',
            'monitoring tools'
        ]
    )[1 + ((i / 3) % 5)]
    || ', '
    || (
        ARRAY[
            'scaling patterns',
            'caching layers',
            'security hardening',
            'disaster recovery',
            'capacity planning'
        ]
    )[1 + ((i / 7) % 5)]
    || ', and '
    || (
        ARRAY[
            'best practices',
            'common pitfalls',
            'real-world examples',
            'benchmarking methods',
            'troubleshooting guides'
        ]
    )[1 + ((i / 11) % 5)]
    || '. '
    || repeat(
        'Additional content for document '
        || i || '. ', 5
    ) AS body,

    (
        ARRAY[
            'engineering', 'operations',
            'security', 'architecture',
            'tutorials'
        ]
    )[1 + (i % 5)] AS category
FROM generate_series(1, 50000) AS s (i);

CREATE INDEX IF NOT EXISTS idx_fts_pgroonga ON fts_documents USING pgroonga (
    title pgroonga_text_full_text_search_ops_v2,
    body pgroonga_text_full_text_search_ops_v2
);

ANALYZE fts_documents;

-- enable_seqscan / enable_bitmapscan are still off (set local above), so the
-- planner takes the pgroonga index whenever the operator allows it.
select ok(
  pg_temp.plan_of($$select id from fts_documents where body &@~ 'PostgreSQL'$$) ~ 'idx_fts_pgroonga',
  '50K rows: a body term query uses the pgroonga index'
);

-- Query 1: Simple term search
-- "PostgreSQL internals" included when i / 3 % 5 = 0.
-- That's 3 every 15 integers, so 9,999 times from 1..49,995 and
-- 2 more times from 49,996..50,000.
select is(
  (select count(*) from fts_documents where body &@~ 'PostgreSQL'),
  10001::bigint,
  '50K rows: simple term count'
);
select is(
  (select count(*) from fts_documents where body ilike '%postgresql%'),
  10001::bigint,
  '50K rows: simple term count matches an ILIKE oracle (no index)'
);

-- Query 2: Multi-term search
-- "performance" only occurs in bodies with i % 5 = 0
-- "optimization" only in bodies with i % 5 = 1
select is(
  (select count(*) from fts_documents where body &@~ 'performance optimization'),
  0::bigint,
  '50K rows: multi-term AND query as in the hosted check matches nothing'
);
select is(
  (select count(*) from fts_documents where body ~* 'performance' and body ~* 'optimization'),
  0::bigint,
  '50K rows: ... and the regex oracle agrees'
);

-- Ranked variant that does produce scores: 3,334 bodies contain both
-- "PostgreSQL" and "optimization" (score 2), 13,333 contain just one (score 1).
-- Top 10 by score then id are therefore the first ten two-term documents.
--
-- pgroonga_score has no heap ctid on OrioleDB, so skip there as above.
\if :docs_is_orioledb
  select skip('pgroonga_score cannot be used on OrioleDB tables (no heap ctid)', 1);
\else
  select is(
    (select array_agg(id || ':' || round(score)::int order by score desc, id)
     from (
       select id, pgroonga_score(tableoid, ctid) as score
       from fts_documents where body &@~ 'PostgreSQL OR optimization'
       order by score desc, id
       limit 10
     ) t),
    array['1:2', '16:2', '31:2', '46:2', '61:2', '76:2', '91:2', '106:2', '121:2', '136:2'],
    '50K rows: scored top 10 by relevance, ties broken by id'
  );
\endif

-- Query 3: category-filtered count, with an ILIKE oracle.
select is(
  (select count(*) from fts_documents where body &@~ 'security' and category = 'engineering'),
  2858::bigint,
  '50K rows: category-filtered term count'
);
select is(
  (select count(*) from fts_documents where body ilike '%security%' and category = 'engineering'),
  2858::bigint,
  '50K rows: category-filtered count matches an ILIKE oracle'
);

-- Query 4: title match + keyword highlighting. Titles contain both words when
-- i % 25 = 0, i.e. 2,000 rows; document 25 is the first.
select is(
  (select count(*) from fts_documents where title &@~ 'database design'),
  2000::bigint,
  '50K rows: multi-term title query count'
);
select is(
  (select pgroonga_highlight_html(title, pgroonga_query_extract_keywords('database design'))
   from fts_documents where title &@~ 'database design' order by id limit 1),
  'Document 25: Introduction to <span class="keyword">Database</span> <span class="keyword">Design</span>',
  '50K rows: highlighted title of the first match'
);

select * from finish();

rollback;

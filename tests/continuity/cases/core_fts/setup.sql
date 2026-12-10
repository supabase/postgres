-- core_fts setup: a custom text search dictionary and configuration (a copy of
-- english whose stemmer uses the German stop list, so "the" is searchable and
-- "und"/"die" are not), plus an articles table with a stored generated
-- tsvector (GIN) and a simple-config tsvector (GiST). No rows (populate.sql
-- adds them). No extensions needed.
create schema ts_core_fts;

create text search dictionary ts_core_fts.ts_core_fts_dict (
  template = snowball, language = english, stopwords = german
);
create text search configuration ts_core_fts.ts_core_fts_cfg (copy = pg_catalog.english);
alter text search configuration ts_core_fts.ts_core_fts_cfg
  alter mapping replace pg_catalog.english_stem with ts_core_fts.ts_core_fts_dict;

create table ts_core_fts.articles (
  id    int primary key,
  title text not null,
  body  text not null,
  -- title weighted A, body B, english configuration
  tsv   tsvector generated always as (
          setweight(to_tsvector('pg_catalog.english', title), 'A') ||
          setweight(to_tsvector('pg_catalog.english', body), 'B')) stored,
  -- plain simple configuration, no stemming or stop words
  tsv_simple tsvector generated always as (to_tsvector('pg_catalog.simple', body)) stored,
  -- the custom configuration (a regconfig literal is immutable)
  tsv_cfg tsvector generated always as (to_tsvector('ts_core_fts.ts_core_fts_cfg'::regconfig, body)) stored
);
create index articles_tsv_gin on ts_core_fts.articles using gin (tsv);
create index articles_simple_gist on ts_core_fts.articles using gist (tsv_simple);
create index articles_cfg_gin on ts_core_fts.articles using gin (tsv_cfg);

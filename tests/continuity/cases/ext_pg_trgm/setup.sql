-- ext_pg_trgm setup: pg_trgm in the `extensions` schema (Supabase convention)
-- and a table whose two text columns hold identical values, one under a GIN
-- gin_trgm_ops index and one under a GiST gist_trgm_ops index, so each access
-- method is checked on its own. No rows: populate.sql adds them.
create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;

set search_path = ts_ext_pg_trgm, extensions, public;

create schema ts_ext_pg_trgm;

create table ts_ext_pg_trgm.words (
  id int primary key,
  g  text not null,   -- same value as s; carries the GIN index
  s  text not null    -- same value as g; carries the GiST index
);
create index words_g_gin on ts_ext_pg_trgm.words using gin (g gin_trgm_ops);
create index words_s_gist on ts_ext_pg_trgm.words using gist (s gist_trgm_ops);

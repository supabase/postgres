-- ext_hstore setup: hstore in `extensions`; a table with one GIN-indexed and
-- one GiST-indexed hstore column holding the same data. No rows.
create schema if not exists extensions;
create extension if not exists hstore with schema extensions;

create schema ts_ext_hstore;
set search_path = ts_ext_hstore, extensions, public;

create table ts_ext_hstore.docs (
  id int primary key,
  g  hstore not null,
  s  hstore not null
);
create index docs_g_gin  on ts_ext_hstore.docs using gin  (g);
create index docs_s_gist on ts_ext_hstore.docs using gist (s);

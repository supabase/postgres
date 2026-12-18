-- ext_ltree setup: ltree in `extensions`; a tree table with a GiST index and
-- a btree index on the ltree column. No rows.
create schema if not exists extensions;
create extension if not exists ltree with schema extensions;

create schema ts_ext_ltree;
set search_path = ts_ext_ltree, extensions, public;

create table ts_ext_ltree.tree (
  id   int primary key,
  path ltree not null
);
create index tree_path_gist  on ts_ext_ltree.tree using gist (path);
create index tree_path_btree on ts_ext_ltree.tree using btree (path);

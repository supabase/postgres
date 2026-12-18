-- ext_amcheck setup: amcheck (supautils pins it to pg_catalog and its
-- after-create script grants postgres EXECUTE) and one table carrying four
-- btree indexes: pkey, default-collation text, "C" text, and a covering
-- expression-free index with INCLUDE. No rows: populate.sql adds them.
create extension if not exists amcheck;

create schema ts_ext_amcheck;

create table ts_ext_amcheck.items (
  id   int primary key,
  name text not null,
  tag  text collate "C" not null
);
create index items_name_idx on ts_ext_amcheck.items (name);
create index items_tag_idx on ts_ext_amcheck.items (tag);
create index items_cover_idx on ts_ext_amcheck.items (tag) include (name);

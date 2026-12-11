-- ext_citext setup: citext in the `extensions` schema and a table with a
-- citext unique (btree) column and a citext plain column. No rows.
create schema if not exists extensions;
create extension if not exists citext with schema extensions;

create schema ts_ext_citext;
set search_path = ts_ext_citext, extensions, public;

create table ts_ext_citext.users (
  id    int primary key,
  email citext not null unique,
  name  citext
);
create index users_name_idx on ts_ext_citext.users (name);

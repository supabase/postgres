-- ext_bloom setup: bloom in the `extensions` schema and a table with two bloom
-- indexes: one over six int columns plus a text column with non-default
-- length/col options (so a lost reloption would change false-positive rates
-- and show in verify), and one default-options bloom over two columns. Bloom is
-- lossy: every index scan is rechecked against the heap, so results must
-- always equal a sequential scan. No rows: populate.sql adds them.
create schema if not exists extensions;
create extension if not exists bloom with schema extensions;

set search_path = ts_ext_bloom, extensions, public;

create schema ts_ext_bloom;

create table ts_ext_bloom.t (
  id int primary key,
  a  int  not null,
  b  int  not null,
  c  int  not null,
  d  int  not null,
  e  int  not null,
  f  int  not null,
  s  text not null
);
create index t_bloom_wide on ts_ext_bloom.t using bloom (a, b, c, d, e, f, s)
  with (length = 80, col1 = 3, col2 = 3, col3 = 2, col4 = 2, col5 = 2, col6 = 2, col7 = 4);
create index t_bloom_default on ts_ext_bloom.t using bloom (a, s);

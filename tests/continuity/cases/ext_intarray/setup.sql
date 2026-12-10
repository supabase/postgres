-- ext_intarray setup: intarray in `extensions`; a table with a GiST
-- (gist__int_ops) and a GIN (gin__int_ops) indexed int[] column. No rows.
create schema if not exists extensions;
create extension if not exists intarray with schema extensions;

create schema ts_ext_intarray;
set search_path = ts_ext_intarray, extensions, public;

create table ts_ext_intarray.arrs (
  id int primary key,
  g  int[] not null,
  n  int[] not null
);
create index arrs_g_gist on ts_ext_intarray.arrs using gist (g gist__int_ops);
create index arrs_n_gin  on ts_ext_intarray.arrs using gin  (n gin__int_ops);

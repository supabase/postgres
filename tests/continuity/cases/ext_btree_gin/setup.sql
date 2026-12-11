-- ext_btree_gin setup: btree_gin in the `extensions` schema and one table with
-- a single-column GIN index per scalar type (int4, int8, text under the
-- database default collation, text under "C", timestamp, timestamptz, date,
-- numeric, uuid, bool, float8) plus a two-column GIN index. No rows.
create schema if not exists extensions;
create extension if not exists btree_gin with schema extensions;

set search_path = ts_ext_btree_gin, extensions, public;

create schema ts_ext_btree_gin;

create table ts_ext_btree_gin.t (
  id  int primary key,
  i4  int         not null,
  i8  bigint      not null,
  tx  text        not null,   -- database default collation
  tc  text collate "C" not null,
  ts  timestamp   not null,
  tz  timestamptz not null,
  d   date        not null,
  n   numeric     not null,
  u   uuid        not null,
  b   boolean     not null,
  f8  float8      not null
);
create index t_i4 on ts_ext_btree_gin.t using gin (i4);
create index t_i8 on ts_ext_btree_gin.t using gin (i8);
create index t_tx on ts_ext_btree_gin.t using gin (tx);
create index t_tc on ts_ext_btree_gin.t using gin (tc);
create index t_ts on ts_ext_btree_gin.t using gin (ts);
create index t_tz on ts_ext_btree_gin.t using gin (tz);
create index t_d  on ts_ext_btree_gin.t using gin (d);
create index t_n  on ts_ext_btree_gin.t using gin (n);
create index t_u  on ts_ext_btree_gin.t using gin (u);
create index t_b  on ts_ext_btree_gin.t using gin (b);
create index t_f8 on ts_ext_btree_gin.t using gin (f8);
create index t_multi on ts_ext_btree_gin.t using gin (i4, tc);

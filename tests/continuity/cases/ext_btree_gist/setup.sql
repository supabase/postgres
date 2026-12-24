-- ext_btree_gist setup: btree_gist in the `extensions` schema; one table with a
-- single-column GiST index per scalar type (int4, int8, text default
-- collation, text "C", timestamp, timestamptz, date, numeric, uuid, bool,
-- float8) and a bookings table with an exclusion constraint
-- (room WITH =, during WITH &&) -- the classic reason to install btree_gist.
-- No rows: populate.sql adds them.
create schema if not exists extensions;
create extension if not exists btree_gist with schema extensions;

set search_path = ts_ext_btree_gist, extensions, public;

create schema ts_ext_btree_gist;

create table ts_ext_btree_gist.t (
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
create index t_i4 on ts_ext_btree_gist.t using gist (i4);
create index t_i8 on ts_ext_btree_gist.t using gist (i8);
create index t_tx on ts_ext_btree_gist.t using gist (tx);
create index t_tc on ts_ext_btree_gist.t using gist (tc);
create index t_ts on ts_ext_btree_gist.t using gist (ts);
create index t_tz on ts_ext_btree_gist.t using gist (tz);
create index t_d  on ts_ext_btree_gist.t using gist (d);
create index t_n  on ts_ext_btree_gist.t using gist (n);
create index t_u  on ts_ext_btree_gist.t using gist (u);
create index t_b  on ts_ext_btree_gist.t using gist (b);
create index t_f8 on ts_ext_btree_gist.t using gist (f8);
create index t_multi on ts_ext_btree_gist.t using gist (i4, tc);

create table ts_ext_btree_gist.bookings (
  id     int primary key,
  room   int not null,
  during tsrange not null,
  constraint bookings_no_overlap exclude using gist (room with =, during with &&)
);

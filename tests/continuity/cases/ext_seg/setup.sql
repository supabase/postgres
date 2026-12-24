-- ext_seg setup: seg in `extensions`; a table of segments with a GiST index. No rows.
create schema if not exists extensions;
create extension if not exists seg with schema extensions;

create schema ts_ext_seg;
set search_path = ts_ext_seg, extensions, public;

create table ts_ext_seg.segs (
  id int primary key,
  s  seg not null
);
create index segs_s_gist on ts_ext_seg.segs using gist (s);

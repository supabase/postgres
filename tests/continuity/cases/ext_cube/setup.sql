-- ext_cube setup: cube in `extensions` and a table of 2-d points with a GiST index. No rows.
create schema if not exists extensions;
create extension if not exists cube with schema extensions;

create schema ts_ext_cube;
set search_path = ts_ext_cube, extensions, public;

create table ts_ext_cube.pts (
  id int primary key,
  c  cube not null
);
create index pts_c_gist on ts_ext_cube.pts using gist (c);

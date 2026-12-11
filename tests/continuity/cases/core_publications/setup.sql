-- core_publications setup: customer publications covering replica identity
-- variants, publish options, a row filter, a column list and publication via
-- partition root. DDL only, no rows (populate.sql adds them). No subscriptions
-- are created here; drivers do that. Publication names are database-global, so
-- they carry the case prefix.
create schema ts_core_publications;

-- replica identity: default (primary key), full, and using a unique index
create table ts_core_publications.t_default (id int primary key, v text);

create table ts_core_publications.t_full (id int primary key, v text);
alter table ts_core_publications.t_full replica identity full;

create table ts_core_publications.t_index (id int primary key, code text not null, v text);
create unique index t_index_code_key on ts_core_publications.t_index (code);
alter table ts_core_publications.t_index replica identity using index t_index_code_key;

-- row filter and column list (PG15+)
create table ts_core_publications.t_filtered (id int primary key, region text, amount int, note text);

-- partitioned table published as its root
create table ts_core_publications.t_part (id int, v text) partition by range (id);
create table ts_core_publications.t_part_1 partition of ts_core_publications.t_part for values from (0) to (100);
create table ts_core_publications.t_part_2 partition of ts_core_publications.t_part for values from (100) to (200);

create publication ts_core_publications_main
  for table ts_core_publications.t_default, ts_core_publications.t_full, ts_core_publications.t_index
  with (publish = 'insert, update, delete');

create publication ts_core_publications_filtered
  for table ts_core_publications.t_filtered (id, region, amount) where (amount > 0)
  with (publish = 'insert, truncate');

create publication ts_core_publications_root
  for table ts_core_publications.t_part
  with (publish = 'insert, update', publish_via_partition_root = true);

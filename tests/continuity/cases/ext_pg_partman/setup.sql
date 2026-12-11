-- ext_pg_partman setup: pg_partman in the `partman` schema (Supabase
-- convention; the version is chosen by the driver), a native range-partitioned
-- parent and a template table. No rows and no partman config: populate.sql
-- calls create_parent (which also creates partitions and config rows).
create schema if not exists partman;
create extension if not exists pg_partman with schema partman;

create schema ts_ext_pg_partman;

-- partman copies the template's primary key onto every leaf partition
create table ts_ext_pg_partman.events_template (id bigint primary key);

create table ts_ext_pg_partman.events (
  id  bigint not null,
  ts  timestamptz not null,
  val text
) partition by range (ts);

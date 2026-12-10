-- core_partitioning setup: declarative partitioning of every flavour, the way a
-- customer migrates it. No rows (populate.sql adds them).
--   events    RANGE (created date): q1, q2, a DEFAULT partition, and q3 created
--             standalone and ATTACHed afterwards
--   regions   LIST (region): two partitions, deliberately NO default
--   sessions  HASH (id), modulus 4
--   readings  RANGE on two columns (site, day), partitions cut at (site, day)
-- Partitioned PK/unique constraints include the partition key.
create schema ts_core_partitioning;
set search_path to ts_core_partitioning, public, extensions;

create table events (
  id      bigint not null,
  created date   not null,
  kind    text   not null default 'click',
  primary key (id, created)
) partition by range (created);
create table events_2024q1 partition of events for values from ('2024-01-01') to ('2024-04-01');
create table events_2024q2 partition of events for values from ('2024-04-01') to ('2024-07-01');
create table events_other  partition of events default;
create index events_kind_idx on events (kind);

-- built standalone, attached after creation (default partition exists and is scanned)
create table events_2024q3 (like events including defaults including constraints);
alter table events attach partition events_2024q3 for values from ('2024-07-01') to ('2024-10-01');

create table regions (
  id     int  not null,
  region text not null,
  amount numeric(10, 2) not null,
  primary key (id, region)
) partition by list (region);
create table regions_eu partition of regions for values in ('de', 'fr', 'es');
create table regions_na partition of regions for values in ('us', 'ca');

create table sessions (
  id    bigint primary key,
  token text not null
) partition by hash (id);
create table sessions_p0 partition of sessions for values with (modulus 4, remainder 0);
create table sessions_p1 partition of sessions for values with (modulus 4, remainder 1);
create table sessions_p2 partition of sessions for values with (modulus 4, remainder 2);
create table sessions_p3 partition of sessions for values with (modulus 4, remainder 3);

create table readings (
  site  int not null,
  day   int not null,
  value int not null
) partition by range (site, day);
create table readings_a partition of readings for values from (1, 1)  to (1, 50);
create table readings_b partition of readings for values from (1, 50) to (2, 1);
create table readings_c partition of readings for values from (2, 1)  to (2, 50);

-- ext_pg_partman verify: read-only. Fixed 2020/2021 partitions, routed rows,
-- partman config rows (part_config and part_config_sub), template-derived
-- primary keys. Nothing here depends on now().
begin transaction read only;
set local timezone = 'UTC';
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_partman' \gset
set local search_path = :psch, public;

do $$
declare
  r record;
  names text;
begin
  -- structure: parent, yearly children are themselves partitioned, monthly leaves
  assert (select relkind from pg_class where oid = 'ts_ext_pg_partman.events'::regclass) = 'p', 'events is a partitioned table';
  assert (select relkind from pg_class where oid = 'ts_ext_pg_partman.events_p20200101'::regclass) = 'p', 'events_p20200101 is itself partitioned';
  assert (select relkind from pg_class where oid = 'ts_ext_pg_partman.events_p20200101_p20200101'::regclass) = 'r', 'leaf events_p20200101_p20200101 exists';
  assert to_regclass('ts_ext_pg_partman.events_p20200101_p20201201') is not null, 'last monthly leaf of 2020 exists';
  assert to_regclass('ts_ext_pg_partman.events_p20210101_p20210601') is not null, 'leaf for 2021-06 exists';
  assert (select count(*) from pg_inherits where inhparent = 'ts_ext_pg_partman.events_p20200101'::regclass) >= 12, '2020 has monthly leaves';
  assert pg_get_expr(
           (select relpartbound from pg_class where oid = 'ts_ext_pg_partman.events_p20200101_p20200201'::regclass), 0)
         = $b$FOR VALUES FROM ('2020-02-01 00:00:00+00') TO ('2020-03-01 00:00:00+00')$b$,
         'February 2020 leaf has the expected bounds';

  -- rows routed to the right leaves
  select string_agg(tableoid::regclass::text || ':' || id, ',' order by id) into names from ts_ext_pg_partman.events;
  assert names = 'ts_ext_pg_partman.events_p20200101_p20200101:1,ts_ext_pg_partman.events_p20200101_p20200101:2,ts_ext_pg_partman.events_p20200101_p20200201:3,ts_ext_pg_partman.events_p20210101_p20210601:4',
         'rows are routed to their monthly leaves, got ' || coalesce(names, 'null');
  assert (select count(*) from ts_ext_pg_partman.events where ts >= '2020-02-01' and ts < '2020-03-01') = 1, 'range query';

  -- primary key from the template exists on a leaf and is enforced there
  assert exists (select 1 from pg_index i where i.indrelid = 'ts_ext_pg_partman.events_p20200101_p20200101'::regclass and i.indisprimary),
         'template primary key was applied to the leaf';

  -- config: top-level row
  select * into r from part_config where parent_table = 'ts_ext_pg_partman.events';
  assert found, 'part_config row for events';
  assert r.control = 'ts', 'control column, got ' || r.control;
  assert r.partition_type = 'range', 'partition_type, got ' || r.partition_type;
  assert r.partition_interval::interval = interval '1 year', 'partition_interval, got ' || r.partition_interval;
  assert r.premake = 1, 'premake, got ' || r.premake;
  assert r.template_table = 'ts_ext_pg_partman.events_template', 'template_table, got ' || coalesce(r.template_table, 'null');
  assert r.retention is null and r.retention_keep_table, 'no retention configured, keep_table true';
  assert r.infinite_time_partitions, 'infinite_time_partitions kept';
  assert r.automatic_maintenance = 'on', 'automatic_maintenance, got ' || r.automatic_maintenance;
  assert r.datetime_string = 'YYYYMMDD', 'datetime_string, got ' || r.datetime_string;

  -- config: the 2020 child is itself a partman parent, and a sub-config row exists
  select * into r from part_config where parent_table = 'ts_ext_pg_partman.events_p20200101';
  assert found, 'part_config row for the 2020 sub-parent';
  assert r.partition_interval::interval = interval '1 month', 'sub-parent interval, got ' || r.partition_interval;
  assert r.premake = 1, 'sub-parent premake, got ' || r.premake;
  assert (select count(*) from part_config_sub where sub_parent = 'ts_ext_pg_partman.events') = 1, 'one part_config_sub row';
  assert (select sub_partition_interval::interval from part_config_sub where sub_parent = 'ts_ext_pg_partman.events') = interval '1 month', 'sub_partition_interval';
  assert (select sub_control from part_config_sub where sub_parent = 'ts_ext_pg_partman.events') = 'ts', 'sub_control';

  -- partman's own naming functions
  assert (select partition_table from show_partition_name('ts_ext_pg_partman.events', '2021-06-15')) = 'events_p20210101',
         'show_partition_name, top level';
  assert (select partition_table from show_partition_name('ts_ext_pg_partman.events_p20210101', '2021-06-15')) = 'events_p20210101_p20210601',
         'show_partition_name, sub level';
  assert (select count(*) from show_partitions('ts_ext_pg_partman.events') where partition_tablename in ('events_p20200101', 'events_p20210101')) = 2,
         'show_partitions lists the fixed yearly partitions';
end $$;
commit;

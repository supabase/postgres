-- ext_pg_partman populate: a two-level set (yearly partitions, each
-- sub-partitioned monthly), starting at a fixed 2020-01-01, plus 4 rows.
-- Partition creation beyond the start is now()-relative (premake), so
-- verify only relies on the fixed 2020/2021 partitions.
set timezone = 'UTC';
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_partman' \gset

select :psch.create_parent(
  p_parent_table := 'ts_ext_pg_partman.events',
  p_control := 'ts',
  p_interval := '1 year',
  p_premake := 1,
  p_start_partition := '2020-01-01',
  p_template_table := 'ts_ext_pg_partman.events_template',
  p_default_table := false);

-- children are not yet partitioned, and empty, so converting them is safe
select :psch.create_sub_parent(
  p_top_parent := 'ts_ext_pg_partman.events',
  p_control := 'ts',
  p_interval := '1 month',
  p_declarative_check := 'yes',
  p_premake := 1,
  p_start_partition := '2020-01-01',
  p_default_table := false);

-- explicit non-default config values that must survive a transition
update :psch.part_config
   set retention_keep_table = true, infinite_time_partitions = true, automatic_maintenance = 'on'
 where parent_table = 'ts_ext_pg_partman.events';

insert into ts_ext_pg_partman.events (id, ts, val) values
  (1, '2020-01-15 12:00:00+00', 'jan 2020'),
  (2, '2020-01-31 23:59:59+00', 'end of jan 2020'),
  (3, '2020-02-01 00:00:00+00', 'start of feb 2020'),
  (4, '2021-06-15 08:00:00+00', 'jun 2021');

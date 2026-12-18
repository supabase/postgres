-- ext_pg_partman touch: writes through the populated partition set and runs
-- maintenance with retention, then rolls back so verify.sql still passes.
begin;
set local timezone = 'UTC';
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_partman' \gset

do $$
begin
  -- inserts route to the right pre-existing leaf, and the leaf's template pk is enforced
  insert into ts_ext_pg_partman.events (id, ts, val) values (100, '2021-03-10 00:00:00+00', 'mar 2021');
  assert (select tableoid::regclass::text from ts_ext_pg_partman.events where id = 100) = 'ts_ext_pg_partman.events_p20210101_p20210301',
         'new row lands in the March 2021 leaf';
  begin
    insert into ts_ext_pg_partman.events (id, ts, val) values (100, '2021-03-11 00:00:00+00', 'dup');
    assert false, 'duplicate id in the same leaf must violate the template primary key';
  exception when unique_violation then null;
  end;

  -- an out-of-range row (no default partition) is rejected
  begin
    insert into ts_ext_pg_partman.events (id, ts, val) values (101, '2019-12-31 23:59:59+00', 'too early');
    assert false, 'row before the first partition must be rejected';
  exception when check_violation then null;
  end;
end $$;

-- retention: old partitions (2020, 2021) are dropped by maintenance; the
-- config row for the retained parent keeps working
update :psch.part_config set retention = '1 year', retention_keep_table = false
 where parent_table = 'ts_ext_pg_partman.events';
select :psch.run_maintenance('ts_ext_pg_partman.events');

select set_config('tsx.cur_year_part', to_char(date_trunc('year', now() at time zone 'UTC'), '"events_p"YYYY"0101"'), true);
do $$
begin
  assert to_regclass('ts_ext_pg_partman.events_p20200101') is null, 'retention dropped the 2020 partition';
  assert to_regclass('ts_ext_pg_partman.events_p20210101') is null, 'retention dropped the 2021 partition';
  assert (select count(*) from ts_ext_pg_partman.events) = 0, 'rows in dropped partitions are gone';
  -- premake/infinite_time_partitions: a partition for the current year exists
  assert to_regclass('ts_ext_pg_partman.' || current_setting('tsx.cur_year_part')) is not null,
         'maintenance keeps the current-year partition: ' || current_setting('tsx.cur_year_part');
end $$;
rollback;

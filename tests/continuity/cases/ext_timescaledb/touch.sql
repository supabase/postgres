-- Guard: timescaledb is only shipped for PostgreSQL 15. Where the extension is not
-- available and the case's own objects are absent, report that and exit successfully
-- (conform.sh reports "n/a"). If the case schema exists, the extension was lost: fail.
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail,
       to_regnamespace('ts_ext_timescaledb') is not null as present \gset
\if :avail
\else
  \if :present
    do $$ begin raise exception 'continuity: ext_timescaledb: case objects exist but timescaledb is not available on this server'; end $$;
  \endif
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif

-- ext_timescaledb touch: write through the populated hypertable: update and
-- delete in an existing chunk, insert into a not-yet-existing day (which must
-- create a fourth chunk), then restore exactly what populate wrote.
set timezone = 'UTC';
do $$
declare
  n bigint;
  got text;
begin
  update ts_ext_timescaledb.readings set temperature = temperature + 1000
   where recorded_at = '2024-01-02 00:00+00';
  select temperature::text into got from ts_ext_timescaledb.readings where recorded_at = '2024-01-02 00:00+00';
  assert got = '1144', 'update through the hypertable: expected 1144, got ' || coalesce(got, 'null');
  update ts_ext_timescaledb.readings set temperature = temperature - 1000
   where recorded_at = '2024-01-02 00:00+00';

  insert into ts_ext_timescaledb.readings values ('2024-01-04 12:00+00', 3, 500), ('2024-01-04 12:10+00', 3, 501);
  select count(*) into n from timescaledb_information.chunks
   where hypertable_schema = 'ts_ext_timescaledb' and hypertable_name = 'readings';
  assert n = 4, 'inserting into a new day should create a 4th chunk, chunks: ' || n;

  delete from ts_ext_timescaledb.readings where sensor_id = 3;
  select count(*) into n from ts_ext_timescaledb.readings;
  assert n = 432, 'after delete expected 432 rows, got ' || n;
end $$;

-- drop the extra chunk (a separate statement from the reads of it)
do $$
declare
  dropped int;
begin
  select count(*) into dropped
    from drop_chunks('ts_ext_timescaledb.readings', newer_than => timestamptz '2024-01-04 00:00+00');
  assert dropped = 1, 'drop_chunks should drop the one extra chunk, dropped ' || dropped;
end $$;

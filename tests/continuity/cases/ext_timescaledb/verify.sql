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

-- ext_timescaledb verify: read-only. Expects exactly what populate.sql wrote:
-- three 1-day chunks holding 144 rows each, exact time_bucket aggregates, and
-- the sensor index agreeing with a sequential scan.
begin transaction read only;
set local timezone = 'UTC';

do $$
declare
  got text;
  n bigint;
begin
  select count(*) into n from timescaledb_information.hypertables
   where hypertable_schema = 'ts_ext_timescaledb' and hypertable_name = 'readings';
  assert n = 1, 'readings should be a registered hypertable, hypertables found: ' || n;

  select time_interval::text into got from timescaledb_information.dimensions
   where hypertable_schema = 'ts_ext_timescaledb' and hypertable_name = 'readings';
  assert got = '1 day', 'chunk interval should be 1 day, got ' || coalesce(got, 'null');

  select count(*) into n from timescaledb_information.chunks
   where hypertable_schema = 'ts_ext_timescaledb' and hypertable_name = 'readings';
  assert n = 3, 'expected 3 chunks, got ' || n;

  select string_agg(range_start::text || ' .. ' || range_end::text, '; ' order by range_start) into got
    from timescaledb_information.chunks
   where hypertable_schema = 'ts_ext_timescaledb' and hypertable_name = 'readings';
  assert got = '2024-01-01 00:00:00+00 .. 2024-01-02 00:00:00+00; 2024-01-02 00:00:00+00 .. 2024-01-03 00:00:00+00; 2024-01-03 00:00:00+00 .. 2024-01-04 00:00:00+00',
    'chunk ranges were ' || got;

  select string_agg(c::text, ',' order by f) into got from (
    select count(*) as c, min(recorded_at) as f
      from ts_ext_timescaledb.readings group by tableoid) t;
  assert got = '144,144,144', 'rows per chunk should be 144,144,144, got ' || got;

  select count(*) into n from ts_ext_timescaledb.readings;
  assert n = 432, 'expected 432 rows, got ' || n;
end $$;

-- Daily buckets: exact counts, averages, extremes.
do $$
declare
  got text;
begin
  select string_agg(to_char(d, 'DD') || ':' || n || ':' || a || ':' || lo || ':' || hi, ' ' order by d) into got
    from (select time_bucket('1 day', recorded_at) as d, count(*) as n,
                 avg(temperature) as a, min(temperature) as lo, max(temperature) as hi
            from ts_ext_timescaledb.readings group by 1) t;
  assert got = '01:144:71.5:0:143 02:144:215.5:144:287 03:144:359.5:288:431',
    'daily buckets were ' || got;

  -- sensor 1 reads at even i: hour 0 = {0,2,4}, hour 1 = {6,8,10}
  select string_agg(to_char(b, 'HH24') || ':' || n || ':' || a, ' ' order by b) into got
    from (select time_bucket('1 hour', recorded_at) as b, count(*) as n, avg(temperature) as a
            from ts_ext_timescaledb.readings
           where sensor_id = 1 and recorded_at < '2024-01-01 02:00+00' group by 1) t;
  assert got = '00:3:2 01:3:8', 'hourly buckets for sensor 1 were ' || got;
end $$;

-- The secondary index and a sequential scan agree.
do $$
declare
  via_index text;
  via_seq text;
  q constant text := $q$select count(*) || '/' || sum(temperature) from ts_ext_timescaledb.readings
                        where sensor_id = 2 and recorded_at >= '2024-01-02 00:00+00'$q$;
begin
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_bitmapscan', 'off', true);
  execute q into via_index;
  perform set_config('enable_seqscan', 'on', true);
  perform set_config('enable_indexscan', 'off', true);
  execute q into via_seq;
  assert via_index = via_seq, format('index scan (%s) and seq scan (%s) disagree', via_index, via_seq);
  assert via_seq = '144/41472', 'sensor 2 from day 2 on: expected 144/41472, got ' || via_seq;
end $$;
commit;

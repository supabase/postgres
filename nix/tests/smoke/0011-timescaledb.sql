-- TimescaleDB: hypertable with a 1-day chunk interval over 3 fixed days of data

select
  exists (select 1 from pg_available_extensions where name = 'timescaledb')
  and current_setting('shared_preload_libraries') ~ 'timescaledb'
  as has_timescaledb \gset

\if :has_timescaledb
\else
  begin;
  set local role postgres;
  create extension pgtap with schema extensions;
  reset role;
  select plan(1);
  select skip('timescaledb is not available (it is only shipped for PostgreSQL 15)', 1);
  select * from finish();
  rollback;
  \quit
\endif

begin;

set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(12);

set session authorization postgres;
set local timezone = 'UTC';

create extension timescaledb;

create table sensor_data (
  recorded_at timestamptz not null,
  sensor_id int not null,
  temperature double precision not null
);

select is(
  (select table_name::text from create_hypertable('sensor_data', 'recorded_at', chunk_time_interval => interval '1 day')),
  'sensor_data',
  'create_hypertable converts the table'
);

select is(
  (select time_interval from timescaledb_information.dimensions where hypertable_name = 'sensor_data'),
  interval '1 day',
  'the time dimension has a 1-day chunk interval'
);

-- 3 days of readings, one every 10 minutes (432 rows): reading i is at
-- 2024-01-01 00:00 UTC + 10 minutes * i, from sensor 1 + i % 2, with
-- temperature i. Hour h therefore holds i = 6h .. 6h+5, and day d holds
-- i = 144d .. 144d+143.
insert into sensor_data
select
  timestamptz '2024-01-01 00:00:00+00' + i * interval '10 minutes',
  1 + i % 2,
  i
from generate_series(0, 431) as s (i);

select is(
  (select count(*) from timescaledb_information.chunks where hypertable_name = 'sensor_data'),
  3::bigint,
  'three days of data create exactly three 1-day chunks'
);

select is(
  (select min(range_start)::text || ' .. ' || max(range_end)::text
   from timescaledb_information.chunks where hypertable_name = 'sensor_data'),
  '2024-01-01 00:00:00+00 .. 2024-01-04 00:00:00+00',
  'chunks cover the day-aligned range'
);

select is(
  (select array_agg(n order by first_ts) from (
    select count(*) as n, min(recorded_at) as first_ts from sensor_data group by tableoid
  ) t),
  array[144::bigint, 144, 144],
  'rows are spread evenly over the chunks'
);

select is(
  time_bucket('1 hour', timestamptz '2024-01-01 10:35:00+00')::text,
  '2024-01-01 10:00:00+00',
  'time_bucket floors to the hour'
);

-- Sensor 1 reads at even i: hour 0 = {0,2,4}, hour 1 = {6,8,10}, hour 2 = {12,14,16}.
select is(
  (select array_agg(to_char(bucket, 'HH24') || ':' || n || ':' || a order by bucket) from (
    select time_bucket('1 hour', recorded_at) as bucket, count(*) as n, avg(temperature) as a
    from sensor_data
    where sensor_id = 1 and recorded_at >= '2024-01-01 00:00+00' and recorded_at < '2024-01-01 03:00+00'
    group by 1
  ) t),
  array['00:3:2', '01:3:8', '02:3:14'],
  'hourly buckets for one sensor have exact counts and averages'
);

select is(
  (select count(distinct time_bucket('1 hour', recorded_at)) from sensor_data),
  72::bigint,
  'three days make 72 hourly buckets'
);

select is(
  (select array_agg(
     to_char(day, 'YYYY-MM-DD') || ' sensors=' || sensors || ' n=' || n || ' avg=' || a || ' min=' || lo || ' max=' || hi
     order by day
   ) from (
    select
      time_bucket('1 day', recorded_at) as day,
      count(distinct sensor_id) as sensors,
      count(*) as n,
      avg(temperature) as a,
      min(temperature) as lo,
      max(temperature) as hi
    from sensor_data
    group by 1
  ) t),
  array[
    '2024-01-01 sensors=2 n=144 avg=71.5 min=0 max=143',
    '2024-01-02 sensors=2 n=144 avg=215.5 min=144 max=287',
    '2024-01-03 sensors=2 n=144 avg=359.5 min=288 max=431'
  ],
  'daily buckets have exact counts, averages, minima and maxima'
);

create function pg_temp.plan_of(q text) returns text
language plpgsql as $$
declare
  line text;
  result text := '';
begin
  for line in execute 'explain (costs off) ' || q loop
    result := result || line || E'\n';
  end loop;
  return result;
end;
$$;

-- Chunk exclusion: a one-day range touches exactly one chunk.
select is(
  (select count(distinct m[1])
   from regexp_matches(
     pg_temp.plan_of($$select count(*) from sensor_data where recorded_at >= '2024-01-02 00:00+00' and recorded_at < '2024-01-03 00:00+00'$$),
     '(_hyper_\d+_\d+_chunk)',
     'g'
   ) as m),
  1::bigint,
  'a one-day time range is planned against a single chunk'
);

select cmp_ok(hypertable_size('sensor_data'), '>', 0::bigint, 'hypertable_size reports a non-zero size');

-- Run drop_chunks in its own statement: it cannot run in the same query that reads the chunk.
create temp table dropped_chunks as
select drop_chunks('sensor_data', older_than => timestamptz '2024-01-02 00:00:00+00') as chunk;

select is(
  (select count(*) from dropped_chunks) || ' dropped, ' || (select count(*) from sensor_data) || ' rows left',
  '1 dropped, 288 rows left',
  'drop_chunks removes the oldest chunk and its rows'
);

select * from finish();

rollback;

-- Guard: timescaledb is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'timescaledb') as avail \gset
\if :avail
\else
  \echo continuity: ext_timescaledb not applicable: timescaledb is not available on this server
  \quit
\endif

-- ext_timescaledb setup: the extension (apache license build) and one
-- hypertable chunked by 1 day with a secondary index. No rows: populate.sql
-- adds them.
create extension if not exists timescaledb;

create schema ts_ext_timescaledb;

create table ts_ext_timescaledb.readings (
  recorded_at timestamptz not null,
  sensor_id   int not null,
  temperature double precision not null
);
select create_hypertable('ts_ext_timescaledb.readings', 'recorded_at',
                         chunk_time_interval => interval '1 day');
create index readings_sensor_idx
  on ts_ext_timescaledb.readings (sensor_id, recorded_at);

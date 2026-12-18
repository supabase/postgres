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

-- ext_timescaledb exercise: self-contained hypertable in a per-backend schema,
-- rolled back. Covers chunking, time_bucket, chunk exclusion results and
-- drop_chunks on data of its own.
begin;
set local timezone = 'UTC';
select 'tsx_ext_timescaledb_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', public', true);

create table r (ts timestamptz not null, sensor int not null, v int not null);
select create_hypertable('r', 'ts', chunk_time_interval => interval '1 day');
insert into r select timestamptz '2024-03-01 00:00+00' + i * interval '30 minutes', i % 2, i
  from generate_series(0, 143) as s (i);   -- 3 days, 48 per day
create index on r (sensor, ts);

do $$
declare
  cnt bigint; got text;
begin
  select count(*) into cnt from timescaledb_information.chunks
   where hypertable_schema = current_schema and hypertable_name = 'r';
  assert cnt = 3, 'expected 3 chunks, got ' || cnt;

  select string_agg(c || ':' || s, ' ' order by d) into got
    from (select time_bucket('1 day', ts) as d, count(*) as c, sum(v) as s from r group by 1) t;
  assert got = '48:1128 48:3432 48:5736', 'daily buckets were ' || got;

  select string_agg(b::text, ',' order by b) into got
    from (select time_bucket('6 hours', ts) as b from r where ts < '2024-03-01 12:00+00' group by 1) t;
  assert got = '2024-03-01 00:00:00+00,2024-03-01 06:00:00+00', '6h buckets were ' || got;

  select count(*) into cnt from r where sensor = 1 and ts >= '2024-03-02 00:00+00' and ts < '2024-03-03 00:00+00';
  assert cnt = 24, 'sensor 1 on day 2: expected 24, got ' || cnt;
end $$;

do $$
declare
  dropped int;
  cnt bigint;
begin
  select count(*) into dropped from drop_chunks('r', older_than => timestamptz '2024-03-02 00:00+00');
  assert dropped = 1, 'drop_chunks should drop one chunk, dropped ' || dropped;
  select count(*) into cnt from r;
  assert cnt = 96, 'expected 96 rows after drop_chunks, got ' || cnt;
end $$;
rollback;

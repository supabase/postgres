-- ext_tsm_system_rows exercise: TABLESAMPLE SYSTEM_ROWS; row counts only (which rows are chosen is not asserted).
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'tsm_system_rows') as need \gset
\if :need
do $$
begin
  create extension if not exists tsm_system_rows schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_tsm_system_rows_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table t (id int primary key);
insert into t select generate_series(1, 100);
do $$
declare
  n int;
begin
  select count(*) into n from t tablesample system_rows(10);
  assert n = 10, 'system_rows(10) on 100 rows returned ' || n;
  select count(*) into n from t tablesample system_rows(1000);
  assert n = 100, 'system_rows(1000) on 100 rows returns all rows, got ' || n;
  select count(*) into n from t tablesample system_rows(0);
  assert n = 0, 'system_rows(0) returns no rows, got ' || n;
  select count(distinct id) into n from t tablesample system_rows(25);
  assert n = 25, 'sampled rows are distinct, got ' || n;
  assert not exists (select 1 from t tablesample system_rows(25) where id not between 1 and 100), 'sampled rows come from the table';
end $$;
rollback;

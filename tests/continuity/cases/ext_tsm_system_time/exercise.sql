-- ext_tsm_system_time exercise: TABLESAMPLE SYSTEM_TIME; row-count bounds only (timing makes exact counts unstable).
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
begin;
select 'tsx_ext_tsm_system_time_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table t (id int primary key);
insert into t select generate_series(1, 100);
do $$
declare
  n int;
begin
  select count(*) into n from t tablesample system_time(1000);
  assert n between 1 and 100, 'system_time(1000) on 100 rows returned ' || n;
  select count(distinct id) into n from t tablesample system_time(1000);
  assert n between 1 and 100, 'system_time sampled ids distinct count ' || n;
  assert not exists (select 1 from t tablesample system_time(1000) where id not between 1 and 100), 'sampled rows come from the table';
end $$;
rollback;

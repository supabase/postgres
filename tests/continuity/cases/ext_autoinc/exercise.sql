-- ext_autoinc exercise: autoinc fills a zero/null column from a sequence; explicit values pass through.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'autoinc') as need \gset
\if :need
do $$
begin
  create extension if not exists autoinc schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_autoinc_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create sequence s;
create table t (id int, n int);
create trigger t_ai before insert on t for each row execute function autoinc('id', 's');
do $$
declare
  got text;
begin
  insert into t (id, n) values (0, 1), (null, 2), (50, 3), (0, 4);
  select string_agg(id::text, ',' order by n) into got from t;
  assert got = '1,2,50,3', 'autoinc ids by insertion order, got ' || got;
end $$;
rollback;

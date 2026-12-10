-- ext_tablefunc exercise: crosstab, connectby and normal_rand (stddev 0 so deterministic).
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'tablefunc') as need \gset
\if :need
do $$
begin
  create extension if not exists tablefunc schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_tablefunc_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table sales (yr int, q text, amt int);
insert into sales values (2023,'q1',10),(2023,'q2',20),(2023,'q3',30),(2024,'q1',40),(2024,'q3',60);
create table tree (id int primary key, parent_id int);
insert into tree values (1, null), (2, 1), (3, 1), (4, 2), (5, 2), (6, 4);

do $$
declare
  r text;
begin
  select string_agg(yr || ':' || coalesce(q1::text, '-') || ',' || coalesce(q2::text, '-') || ',' || coalesce(q3::text, '-'), ' ' order by yr) into r
    from crosstab('select yr, q, amt from sales order by 1, 2', 'select distinct q from sales order by 1')
         as ct (yr int, q1 int, q2 int, q3 int);
  assert r = '2023:10,20,30 2024:40,-,60', 'crosstab(text,text) pivot, got ' || r;

  select string_agg(yr || ':' || coalesce(q1::text, '-') || ',' || coalesce(q2::text, '-'), ' ' order by yr) into r
    from crosstab('select yr, q, amt from sales where q in (''q1'', ''q2'') order by 1, 2')
         as ct (yr int, q1 int, q2 int);
  assert r = '2023:10,20 2024:40,-', 'crosstab(text) one-arg pivot, got ' || r;

  select string_agg(id || '/' || coalesce(parent_id::text, '') || '/' || level || '/' || branch, ' ' order by pos) into r
    from connectby('tree', 'id', 'parent_id', 'id', '1', 0, '~') as t (id int, parent_id int, level int, branch text, pos int);
  assert r = '1//0/1 2/1/1/1~2 4/2/2/1~2~4 6/4/3/1~2~4~6 5/2/2/1~2~5 3/1/1/1~3', 'connectby depth-first walk, got ' || r;

  select string_agg(id::text, ',' order by id) into r
    from connectby('tree', 'id', 'parent_id', '2', 1) as t (id int, parent_id int, level int);
  assert r = '2,4,5', 'connectby with max depth 1 from node 2, got ' || r;

  select string_agg(v::text, ',') into r from normal_rand(3, 5, 0) as v;
  assert r = '5,5,5', 'normal_rand with stddev 0 returns the mean, got ' || r;
  assert (select count(*) from normal_rand(7, 0, 1)) = 7, 'normal_rand row count';
end $$;
rollback;

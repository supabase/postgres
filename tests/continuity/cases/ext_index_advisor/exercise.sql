-- ext_index_advisor exercise: index_advisor(query) on a per-backend table in a
-- rolled-back transaction. Recommendations come from planner costs, so this is
-- the most plan-sensitive case in the suite; it only asserts cases with a huge
-- margin (selective equality on an unindexed column of 20000 rows vs a pkey
-- lookup) and compares costs relatively, never exactly.
-- index_advisor depends on hypopg; install both only when absent.
select not exists (select 1 from pg_extension where extname = 'hypopg') as need_h,
       not exists (select 1 from pg_extension where extname = 'index_advisor') as need_i \gset
\if :need_h
  create schema if not exists extensions;
  create extension if not exists hypopg with schema extensions;
\endif
\if :need_i
  create schema if not exists extensions;
  create extension if not exists index_advisor with schema extensions;
\endif
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'index_advisor' \gset

begin;
select 'tsx_ext_index_advisor_' || pg_backend_pid() as sch \gset
select set_config('tsx.sch', :'sch', true);
create schema :"sch";
create table :"sch".orders (id int primary key, customer int not null, status text not null, note text);
insert into :"sch".orders
  select i, i % 2000, case when i % 10 = 0 then 'open' else 'closed' end, 'n' || i
    from generate_series(1, 20000) i;
analyze :"sch".orders;
set local search_path = :psch, public;

do $$
declare
  s text := current_setting('tsx.sch');
  r record;
begin
  -- 1. selective equality on an unindexed column -> one btree index on it
  select * into r from index_advisor(format('select * from %I.orders where customer = 17', s));
  assert r.errors = '{}', 'no errors for a valid query, got ' || r.errors::text;
  assert r.index_statements = array[format('CREATE INDEX ON %s.orders USING btree (customer)', s)],
         'recommends an index on customer, got ' || r.index_statements::text;
  assert (r.total_cost_after)::text::numeric < (r.total_cost_before)::text::numeric,
         'the recommendation lowers the total cost: ' || r.total_cost_before || ' -> ' || r.total_cost_after;

  -- 2. the same with a bind parameter (how pg_stat_statements text arrives)
  select * into r from index_advisor(format('select * from %I.orders where customer = $1', s));
  assert r.errors = '{}', 'no errors with a parameter, got ' || r.errors::text;
  assert r.index_statements = array[format('CREATE INDEX ON %s.orders USING btree (customer)', s)],
         'recommends an index on customer for the parameterised query, got ' || r.index_statements::text;

  -- 3. a primary key lookup needs nothing
  select * into r from index_advisor(format('select * from %I.orders where id = 17', s));
  assert r.errors = '{}', 'no errors, got ' || r.errors::text;
  assert r.index_statements = '{}', 'nothing to recommend for a pkey lookup, got ' || r.index_statements::text;

  -- 4. the function cleans up after itself: no hypothetical indexes remain
  assert (select count(*) from hypopg_list_indexes) = 0, 'hypothetical indexes were reset';

  -- 5. invalid input is reported in errors[], not raised
  select * into r from index_advisor('select 1; select 2');
  assert r.index_statements = '{}', 'no statements for a rejected query';
  assert r.errors = array['Query must not contain a semicolon'], 'multi-statement error, got ' || r.errors::text;
  select * into r from index_advisor(format('select * from %I.no_such_table where x = 1', s));
  assert array_length(r.errors, 1) = 1 and r.index_statements = '{}', 'missing table is reported in errors, got ' || r.errors::text;
end $$;
rollback;

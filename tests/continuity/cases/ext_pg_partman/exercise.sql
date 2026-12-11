-- ext_pg_partman exercise: a single-level monthly set with a fixed start in
-- a per-backend schema. All inside one transaction (partman functions are
-- plain plpgsql), rolled back, so the shared part_config is untouched.
-- Not covered here: run_maintenance, drop_partition_time and
-- run_maintenance_proc (they take a global advisory lock and silently skip
-- when another session holds it, so concurrent copies would flake; the proc
-- also commits). touch.sql covers run_maintenance + retention.
begin;
set local timezone = 'UTC';
select 'tsx_ext_pg_partman_' || pg_backend_pid() as sch \gset
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'pg_partman' \gset
create schema :"sch";

create table :"sch".t (id bigint not null, ts timestamptz not null, val text) partition by range (ts);
select :psch.create_parent(
  p_parent_table := :'sch' || '.t', p_control := 'ts', p_interval := '1 month',
  p_premake := 2, p_start_partition := '2020-01-01', p_default_table := true);

insert into :"sch".t values
  (1, '2020-01-10', 'a'), (2, '2020-03-05', 'b'), (3, '2020-03-06', 'c');
-- a row outside every partition lands in the default partition
insert into :"sch".t values (4, '1999-01-01', 'old');

select set_config('tsx.sch', :'sch', true);
do $$
declare
  s text := current_setting('tsx.sch');
  psch text;
  cnt int;
begin
  select extnamespace::regnamespace::text into psch from pg_extension where extname = 'pg_partman';
  assert to_regclass(s || '.t_p20200101') is not null and to_regclass(s || '.t_p20200301') is not null,
         'partitions for the fixed start months exist';
  assert to_regclass(s || '.t_default') is not null, 'default partition exists';
  execute format('select count(*) from %I.t_p20200301', s) into cnt;
  assert cnt = 2, 'two rows in March 2020, got ' || cnt;
  execute format('select count(*) from %I.t_default', s) into cnt;
  assert cnt = 1, 'one row in the default partition, got ' || cnt;

  execute format($q$select count(*) from %I.part_config where parent_table = %L and partition_interval::interval = interval '1 month' and premake = 2$q$, psch, s || '.t') into cnt;
  assert cnt = 1, 'part_config row has the requested interval and premake';

  -- explicit creation of an extra partition, then a row routes to it
  execute format($q$select %I.create_partition_time(%L, array['2020-06-01'::timestamptz])$q$, psch, s || '.t');
  assert to_regclass(s || '.t_p20200601') is not null, 'create_partition_time created June 2020';
  execute format($q$insert into %I.t values (5, '2020-06-20', 'e')$q$, s);
  execute format('select count(*) from %I.t_p20200601', s) into cnt;
  assert cnt = 1, 'row routed to the explicitly created partition, got ' || cnt;
  execute format($q$select count(*) from %I.show_partitions(%L) where partition_tablename = 't_p20200601'$q$, psch, s || '.t') into cnt;
  assert cnt = 1, 'show_partitions lists it, got ' || cnt;
end $$;
rollback;

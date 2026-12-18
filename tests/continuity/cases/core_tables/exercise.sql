-- core_tables exercise: self-contained use of ordinary features on a table of
-- its own; uses nothing from setup/populate. Rolled back; safe to run
-- concurrently (names carry the backend pid).
begin;
do $$
declare
  t text := 'tsx_core_tables_' || pg_backend_pid();
  n bigint;
  total numeric;
begin
  execute format('create table %I (id int primary key, grp int not null, val numeric(8,2) not null)', t);
  execute format('insert into %I select i, i %% 10, i * 0.5 from generate_series(1, 1000) as s (i)', t);
  execute format('create index %I on %I (grp)', t || '_grp', t);   -- over existing rows
  execute format('analyze %I', t);

  execute format('select count(*) from %I where grp = 3', t) into n;
  assert n = 100, format('index-backed filter returned %s rows, expected 100', n);

  execute format('update %I set val = val + 1 where grp = 3', t);
  execute format('select sum(val) from %I where grp = 3', t) into total;
  assert total = 25000, format('sum after update was %s', total);

  execute format('delete from %I where grp >= 5', t);
  execute format('select count(*) from %I', t) into n;
  assert n = 500, format('count after delete was %s, expected 500', n);

  assert (select round(2 * 1.005, 2)) = 2.01, 'numeric rounding';
  assert (select lower(upper('Mixed'))) = 'mixed', 'builtin functions';
end $$;
rollback;

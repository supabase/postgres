-- core_publications exercise: what a customer (non-superuser postgres) may do
-- with publications. Run-scoped table and publication; rolled back; safe to run
-- concurrently. No subscriptions.
begin;
do $$
declare
  s text := 'tsx_core_publications_' || pg_backend_pid();
  p text := 'tsx_core_publications_' || pg_backend_pid();
begin
  execute format('create schema %I', s);
  execute format('create table %I.t (id int primary key, a int, b int)', s);
  execute format('create publication %I for table %I.t (id, a) where (id > 0) with (publish = %L)', p, s, 'insert, update');
  assert (select attnames from pg_publication_tables where pubname = p) = array['id', 'a']::name[], 'column list not recorded';
  assert (select rowfilter from pg_publication_tables where pubname = p) = '(id > 0)', 'row filter not recorded';

  -- UPDATE publishing needs the row filter columns in the replica identity: pk id is, so this works
  execute format('insert into %I.t values (1, 1, 1)', s);
  execute format('update %I.t set a = 2', s);

  -- a filter on a non-identity column must reject UPDATE
  execute format('alter publication %I set table %I.t where (a > 0)', p, s);
  begin
    execute format('update %I.t set a = 3', s);
    raise exception 'UPDATE should fail: row filter column a is not in the replica identity';
  exception when others then
    assert sqlstate = '42P10', 'unexpected sqlstate ' || sqlstate || ': ' || sqlerrm;
  end;

  -- rename, and publish options as a whole
  execute format('alter publication %I rename to %I', p, p || '_r');
  execute format('alter publication %I set (publish = %L)', p || '_r', 'delete');
  assert (select pubdelete and not pubinsert and not pubupdate from pg_publication where pubname = p || '_r'),
    'publish option not applied after rename';
  execute format('drop publication %I', p || '_r');
  assert not exists (select 1 from pg_publication where pubname in (p, p || '_r')), 'publication still present after drop';
end $$;
rollback;

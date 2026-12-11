-- core_publications touch: alter publications and write through the replicated
-- tables, then roll everything back (publication DDL is transactional) so
-- verify.sql still passes. Also proves postgres can alter the platform
-- publication supabase_realtime.
begin;
do $$
declare
  n bigint;
begin
  -- writes through each replica identity variant
  update ts_core_publications.t_default set v = 'x' where id = 1;
  update ts_core_publications.t_full set v = 'x' where id = 1;
  update ts_core_publications.t_index set v = 'x' where code = 'code1';
  delete from ts_core_publications.t_full where id = 5;
  get diagnostics n = row_count;
  assert n = 1, 'delete on t_full (replica identity full) affected ' || n;
  insert into ts_core_publications.t_filtered values (10, 'eu', 99, 'z');
  insert into ts_core_publications.t_part values (150, 'new');
  assert (select count(*) from ts_core_publications.t_part_2) = 6, 'insert via partitioned root routed wrongly';

  -- alter membership and options
  alter publication ts_core_publications_main drop table ts_core_publications.t_full;
  assert (select count(*) from pg_publication_tables where pubname = 'ts_core_publications_main') = 2, 'drop table from publication';
  alter publication ts_core_publications_main add table ts_core_publications.t_full;
  alter publication ts_core_publications_main set (publish = 'insert');
  assert not (select pubupdate or pubdelete from pg_publication where pubname = 'ts_core_publications_main'), 'publish option change not applied';
  alter publication ts_core_publications_filtered set table ts_core_publications.t_filtered (id, amount) where (amount > 10);
  assert (select attnames from pg_publication_tables where pubname = 'ts_core_publications_filtered') = array['id', 'amount']::name[], 'column list change not applied';
  assert (select rowfilter from pg_publication_tables where pubname = 'ts_core_publications_filtered') = '(amount > 10)', 'row filter change not applied';

  -- the platform publication: postgres owns it and can change its membership
  alter publication supabase_realtime add table ts_core_publications.t_default;
  assert exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 't_default'),
    'table not added to supabase_realtime';
  alter publication supabase_realtime drop table ts_core_publications.t_default;
  assert not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 't_default'),
    'table not dropped from supabase_realtime';
end $$;
rollback;

-- core_publications verify: read-only. Publications, their options, members,
-- filters, column lists and replica identities; rows intact.
begin transaction read only;
do $$
declare
  r record;
  n bigint;
begin
  -- the platform publication exists, is not FOR ALL TABLES, publishes all DML
  select * into r from pg_publication where pubname = 'supabase_realtime';
  assert found, 'platform publication supabase_realtime is missing';
  assert not r.puballtables, 'supabase_realtime is unexpectedly FOR ALL TABLES';
  assert r.pubinsert and r.pubupdate and r.pubdelete and r.pubtruncate,
    format('supabase_realtime publish flags (i/u/d/t) are %s/%s/%s/%s, expected all true',
           r.pubinsert, r.pubupdate, r.pubdelete, r.pubtruncate);

  -- main publication: options and members
  select * into r from pg_publication where pubname = 'ts_core_publications_main';
  assert found, 'publication ts_core_publications_main is missing';
  assert r.pubinsert and r.pubupdate and r.pubdelete and not r.pubtruncate and not r.puballtables and not r.pubviaroot,
    format('main options i/u/d/t/all/root are %s/%s/%s/%s/%s/%s, expected t/t/t/f/f/f',
           r.pubinsert, r.pubupdate, r.pubdelete, r.pubtruncate, r.puballtables, r.pubviaroot);
  assert r.pubowner = 'postgres'::regrole, 'main publication owner is ' || r.pubowner::regrole;
  assert (select string_agg(tablename, ',' order by tablename) from pg_publication_tables
           where pubname = 'ts_core_publications_main') = 't_default,t_full,t_index',
    'main publication tables are not t_default,t_full,t_index';

  -- filtered publication: insert+truncate only, row filter, column list
  select * into r from pg_publication where pubname = 'ts_core_publications_filtered';
  assert found, 'publication ts_core_publications_filtered is missing';
  assert r.pubinsert and not r.pubupdate and not r.pubdelete and r.pubtruncate,
    format('filtered options i/u/d/t are %s/%s/%s/%s, expected t/f/f/t', r.pubinsert, r.pubupdate, r.pubdelete, r.pubtruncate);
  select * into r from pg_publication_tables where pubname = 'ts_core_publications_filtered';
  assert r.tablename = 't_filtered' and r.schemaname = 'ts_core_publications', 'filtered publication table is ' || r.tablename;
  assert r.attnames = array['id', 'region', 'amount']::name[], 'column list is ' || r.attnames::text || ', expected {id,region,amount}';
  assert r.rowfilter = '(amount > 0)', 'row filter is ' || coalesce(r.rowfilter, 'NULL') || ', expected (amount > 0)';

  -- root publication: via partition root, listed as the parent only
  select * into r from pg_publication where pubname = 'ts_core_publications_root';
  assert found and r.pubviaroot and r.pubinsert and r.pubupdate and not r.pubdelete,
    'root publication must publish insert+update via partition root';
  assert (select string_agg(tablename, ',' order by tablename) from pg_publication_tables
           where pubname = 'ts_core_publications_root') = 't_part',
    'root publication should list only the partitioned parent t_part';

  -- replica identities
  assert (select relreplident from pg_class where oid = 'ts_core_publications.t_default'::regclass) = 'd', 't_default replica identity is not default';
  assert (select relreplident from pg_class where oid = 'ts_core_publications.t_full'::regclass) = 'f', 't_full replica identity is not full';
  assert (select relreplident from pg_class where oid = 'ts_core_publications.t_index'::regclass) = 'i', 't_index replica identity is not using-index';
  assert (select indisreplident from pg_index where indexrelid = 'ts_core_publications.t_index_code_key'::regclass),
    't_index_code_key is not marked as the replica identity index';

  -- data
  assert (select count(*) from ts_core_publications.t_default) = 5, 't_default row count';
  assert (select count(*) from ts_core_publications.t_full) = 5, 't_full row count';
  assert (select string_agg(code, ',' order by id) from ts_core_publications.t_index) = 'code1,code2,code3,code4,code5', 't_index codes';
  select count(*) into n from ts_core_publications.t_filtered;
  assert n = 4, 't_filtered row count ' || n;
  select count(*) into n from ts_core_publications.t_part;
  assert n = 10, 't_part row count ' || n;
  assert (select count(*) from ts_core_publications.t_part_2) = 5, 'partition routing: t_part_2 should hold ids 100..104';
end $$;
commit;

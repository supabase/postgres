-- core_fts touch: writes through the existing table, so the stored generated
-- columns and GIN/GiST indexes must follow; rolled back so verify.sql holds.
begin;
do $$
declare
  a int[];
begin
  insert into ts_core_fts.articles (id, title, body) values
    (101, 'Zebra crossing', 'zebras cross the road near the quick fox'),
    (102, 'Another', 'quick brown zebra');
  update ts_core_fts.articles set body = 'completely different words about hound dogs' where id = 6;
  delete from ts_core_fts.articles where id = 5;

  assert (select tsv::text from ts_core_fts.articles where id = 102) = '''anoth'':1A ''brown'':3B ''quick'':2B ''zebra'':4B',
         'generated tsv computed on insert; got ' || (select tsv::text from ts_core_fts.articles where id = 102);
  assert (select tsv_cfg::text from ts_core_fts.articles where id = 101) like '%''the'':3%', 'custom cfg keeps "the" in a new row';

  set local enable_seqscan = off;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv @@ to_tsquery('english', 'zebra');
  assert a = array[101, 102], 'GIN sees inserted rows; got ' || a::text;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv @@ to_tsquery('english', 'fox');
  assert a = array[1, 101], 'GIN after update of 6 and delete of 5; got ' || a::text;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv @@ to_tsquery('english', 'hound & dog');
  assert a = array[6], 'GIN sees updated body; got ' || a::text;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv @@ phraseto_tsquery('english', 'quick brown');
  assert a = array[1, 102], 'phrase after changes; got ' || a::text;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv_simple @@ to_tsquery('simple', 'quick <-> brown');
  assert a = array[1, 102], 'GiST sees changes; got ' || a::text;
  select array_agg(id order by id) into a from ts_core_fts.articles where tsv_cfg @@ to_tsquery('ts_core_fts.ts_core_fts_cfg', 'the');
  assert a = array[1, 7, 11, 101], 'custom cfg GIN after changes; got ' || a::text;
  -- generated columns cannot be written directly
  begin
    update ts_core_fts.articles set tsv = to_tsvector('x') where id = 1;
    assert false, 'writing a generated column should fail';
  exception when generated_always then null;
  end;
end $$;
rollback;

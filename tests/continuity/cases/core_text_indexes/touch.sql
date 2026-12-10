-- core_text_indexes touch: writes through the existing indexes, asserts that
-- lookups through them see the changes, then rolls back so verify.sql passes.
begin;
do $$
declare
  a text[];
  b text[];
  tg int;
  n bigint;
begin
  insert into ts_core_text_indexes.words (id, word, tag, grp) values
    (1001, 'Zürich', 0, 1), (1002, 'zzz', 0, 2), (1003, 'ZZZ', 1, 3), (1004, 'apple3', 0, 4);
  update ts_core_text_indexes.words set word = 'apple1x' where word = 'apple1';
  delete from ts_core_text_indexes.words where word = 'Banana';
  assert (select count(*) from ts_core_text_indexes.words) = 99, '96 + 4 inserted - 1 deleted';

  -- lookups through the indexes (seq scans disabled) see the changes
  set local enable_seqscan = off;
  select array_agg(word order by word collate "C") into a from ts_core_text_indexes.words where word like 'apple1%';
  assert a = '{apple10,apple1x}', format('prefix lookup after update was %s', a);
  select array_agg(word order by word collate "C") into a from ts_core_text_indexes.words where word like 'zz%';
  assert a = '{zz,zzz}', format('prefix lookup after insert was %s', a);
  assert (select count(*) from ts_core_text_indexes.words where lower(word) = 'zzz') = 2, 'lower() lookup sees both inserted spellings';
  assert (select count(*) from ts_core_text_indexes.words where word collate "C" = 'Banana') = 0, '"C" lookup does not see the deleted row';
  assert (select count(*) from ts_core_text_indexes.words where word = 'Banana') = 0, 'default lookup does not see the deleted row';
  assert (select count(*) from ts_core_text_indexes.words where word = 'Zürich') = 1, 'default lookup sees the inserted row';
  assert (select count(*) from ts_core_text_indexes.words where word = 'apple1') = 0, 'old spelling is gone from the index';
  assert (select count(*) from ts_core_text_indexes.words where grp = 4 and word = 'apple3') = 1, 'multicolumn lookup sees the inserted row';

  -- index-order scan still equals seq scan + sort after the changes
  select array_agg(word) into a from (select word from ts_core_text_indexes.words where word >= 'a' and word < 'c' order by word offset 0) s;
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_indexonlyscan = off; set local enable_bitmapscan = off;
  select array_agg(word) into b from (select word from ts_core_text_indexes.words where word >= 'a' and word < 'c' order by word offset 0) s;
  assert a = b, format('default range after writes: index %s vs seq %s', a, b);
  set local enable_indexscan = on; set local enable_indexonlyscan = on; set local enable_bitmapscan = on;

  -- the unique expression index still enforces lower(word) + tag
  select tag into tg from ts_core_text_indexes.words where word = 'zebra';
  begin
    insert into ts_core_text_indexes.words (id, word, tag, grp) values (1005, 'zEbRa', tg, 0);
    raise exception 'unique index on lower(word) should have rejected zEbRa';
  exception when unique_violation then null;
  end;
  insert into ts_core_text_indexes.words (id, word, tag, grp) values (1006, 'zEbRa', 99, 0);
  assert (select count(*) from ts_core_text_indexes.words where lower(word) = 'zebra') = 4, 'a new tag is accepted';
end $$;
rollback;

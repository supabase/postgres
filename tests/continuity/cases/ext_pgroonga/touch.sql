-- ext_pgroonga touch: writes through all four PGroonga indexes, checks that
-- index-path lookups see the changes, then rolls back so verify.sql still
-- passes (which also shows rolled-back writes do not leak out of the PGroonga
-- files).
begin;
set local search_path = ts_ext_pgroonga, extensions, public;

do $$
declare
  a bigint[];
begin
  insert into ts_ext_pgroonga.docs (id, title, body, ja, tags) values
    (1001, 'Quokka', 'the quokka is a small marsupial', 'クオッカは小さい', array['marsupial', 'au']),
    (1002, 'Needle again', 'needle needle needle needle', '針', array['pin']);
  update ts_ext_pgroonga.docs set body = 'a haystack with no metal', ja = '藁だけ' where id = 101;
  update ts_ext_pgroonga.docs set title = 'Renamed Term' where id = 114;
  delete from ts_ext_pgroonga.docs where id = 107;   -- Tokyo
  assert (select count(*) from ts_ext_pgroonga.docs) = 121, '120 + 2 inserted - 1 deleted';

  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);

  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where body &@~ 'quokka';
  assert a = '{1001}', 'inserted body is found, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where body &@~ 'needle';
  assert a = '{102,1002}', 'needle: 101 was updated away, 1002 inserted, got ' || a::text;
  assert (select id from ts_ext_pgroonga.docs where body &@~ 'needle' order by pgroonga_score(tableoid, ctid) desc, id limit 1) = 1002,
         'four needles outscore three';
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where body &@~ 'metal';
  assert a = '{101}', 'updated body is found, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where ja &@~ '藁';
  assert a = '{101}', 'updated MeCab text is found, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where ja &@~ 'クオッカ';
  assert a = '{1001}', 'inserted Japanese is found, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where title &= 'renamed term';
  assert a = '{114}', 'updated title is found case-insensitively, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where title &= 'exact term';
  assert a = '{115}', 'the old title no longer matches 114, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where tags &@ 'marsupial';
  assert a = '{1001}', 'inserted array element is found, got ' || a::text;
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where tags &@ 'jp';
  assert a = '{108,109}', 'deleted row 107 no longer matches, got ' || a::text;
  assert (select count(*) from ts_ext_pgroonga.docs where body &@~ 'tokyo') = 1, 'tokyo: 107 deleted, 109 remains';

  -- a plain (non-index) evaluation agrees for the default-tokenizer columns
  perform set_config('enable_seqscan', 'on', true);
  perform set_config('enable_indexscan', 'off', true);
  perform set_config('enable_bitmapscan', 'off', true);
  select array_agg(id order by id) into a from ts_ext_pgroonga.docs where body &@~ 'needle';
  assert a = '{102,1002}', 'seq scan agrees on needle, got ' || a::text;
end $$;
rollback;

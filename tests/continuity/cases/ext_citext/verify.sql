-- ext_citext verify: read-only; case-insensitive matching, original case
-- preserved, unique index still citext-aware.
begin transaction read only;
set local search_path = ts_ext_citext, extensions, public;

do $$
declare
  ids int[];
  idx_ids int[];
begin
  assert (select count(*) from ts_ext_citext.users) = 6, 'users has 6 rows';
  assert (select email::text from ts_ext_citext.users where id = 1) = 'Alice@Example.com', 'stored case preserved for id 1';
  assert (select email::text from ts_ext_citext.users where id = 4) = 'dave@Example.COM', 'stored case preserved for id 4';

  assert (select id from ts_ext_citext.users where email = 'ALICE@EXAMPLE.COM') = 1, 'citext = ignores case';
  assert (select id from ts_ext_citext.users where email = 'carol@EXAMPLE.com') = 3, 'citext = ignores case, id 3';
  -- non-ASCII case folding needs a database ctype that folds it (not C/POSIX)
  if lower('É') = 'é' then
    assert (select id from ts_ext_citext.users where name = 'émile') = 6, 'citext = ignores case for non-ASCII (É/é)';
  else
    raise notice 'continuity: ext_citext skipped: non-ASCII case-folding checks (database ctype is C)';
  end if;
  assert (select count(*) from ts_ext_citext.users where email = 'nobody@example.com') = 0, 'no match for absent email';
  assert 'ABC'::citext = 'abc'::citext, 'citext literal equality';
  assert 'ABC'::citext <> 'abd'::citext, 'citext inequality';
  assert 'a'::citext < 'B'::citext, 'citext ordering is case-insensitive: a < B';
  assert (select count(*) from ts_ext_citext.users where email ~ '^eve@') = 1, 'citext ~ regex is case-insensitive';
  assert (select count(*) from ts_ext_citext.users where email like 'alice%') = 1, 'citext LIKE is case-insensitive';
  assert strpos('Hello World'::citext, 'WORLD') = 7, 'strpos on citext ignores case';
  assert replace('Hello'::citext, 'L', 'x') = 'Hexxo', 'replace on citext ignores case';
  assert (select regexp_replace('Foo'::citext, 'O', '0', 'g')) = 'F00', 'regexp_replace on citext';

  -- index vs seqscan
  set local enable_seqscan = off;
  select array_agg(id order by id) into idx_ids from ts_ext_citext.users where name >= 'bob' and id <= 5;
  select array_agg(id order by id) into ids from ts_ext_citext.users where name = any (array['BOB','Eve']::citext[]);
  assert ids = '{2,5}', format('= any via index was %s', ids);
  set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
  select array_agg(id order by id) into ids from ts_ext_citext.users where name >= 'bob' and id <= 5;
  assert ids = idx_ids and ids = '{2,3,4,5}', format('range via index %s vs seq scan %s, expected {2,3,4,5}', idx_ids, ids);

  -- name order for the ASCII-letter rows
  select array_agg(id order by name) into ids from ts_ext_citext.users where id <= 5;
  assert ids = '{1,2,3,4,5}', format('citext order was %s, expected {1,2,3,4,5}', ids);
end $$;

commit;

-- core_fts exercise: self-contained full text search. Parser/dictionary
-- behaviour via literals, a rolled-back private configuration with its own
-- stop dictionary, tsquery algebra, ts_stat, and index == seq checks on a
-- private table (GIN and GiST). Nothing from setup/populate is used.
begin;
do $$
declare
  t text := 'tsx_core_fts_' || pg_backend_pid();
  sfx text := pg_backend_pid()::text;
  p text;
  a int[];
  b int[];
  n bigint;
begin
  -- parser and english/simple dictionaries
  assert to_tsvector('english', 'The running foxes were jumping')::text = '''fox'':3 ''jump'':5 ''run'':2', 'english stems and drops stop words';
  assert to_tsvector('simple', 'The running foxes')::text = '''foxes'':3 ''running'':2 ''the'':1', 'simple does neither';
  assert (select count(*) from ts_token_type('default')) = 23, 'default parser has 23 token types';
  assert (select array_agg(token) from ts_parse('default', 'a@b.com 12 foo') where tokid <> 12) = array['a@b.com', '12', 'foo'], 'ts_parse drops spaces; got ' || (select array_agg(token)::text from ts_parse('default', 'a@b.com 12 foo') where tokid <> 12);
  assert to_tsvector('english', 'foo-bar baz')::text = '''bar'':3 ''baz'':4 ''foo'':2 ''foo-bar'':1', 'hyphenated word indexes whole and parts; got ' || to_tsvector('english', 'foo-bar baz')::text;
  assert to_tsvector('english', 'the a of')::text = '', 'only stop words gives an empty tsvector';
  assert to_tsvector('simple', 'Hello HELLO hello')::text = '''hello'':1,2,3', 'case folded with positions';
  -- non-ASCII case folding needs a database ctype that folds it (not C/POSIX)
  if lower('É') = 'é' then
    assert to_tsvector('english', 'ÉCOLE École école')::text = '''école'':1,2,3', 'lower() applies to non-ASCII under english';
  else
    raise notice 'continuity: core_fts skipped: non-ASCII case-folding checks (database ctype is C)';
  end if;

  -- tsvector / tsquery algebra
  assert strip('a:1A b:2 c:3'::tsvector)::text = '''a'' ''b'' ''c''', 'strip';
  assert setweight('a:1 b:2'::tsvector, 'B')::text = '''a'':1B ''b'':2B', 'setweight';
  assert ('a:1 b:2'::tsvector || 'c:1 a:2'::tsvector)::text = '''a'':1,4 ''b'':2 ''c'':3', 'tsvector || shifts positions; got ' || ('a:1 b:2'::tsvector || 'c:1 a:2'::tsvector)::text;
  assert ts_delete('a:1 b:2 c:3'::tsvector, array['a', 'c'])::text = '''b'':2', 'ts_delete';
  assert (to_tsquery('simple', 'a & b') && to_tsquery('simple', 'c'))::text = '''a'' & ''b'' & ''c''', 'tsquery &&';
  assert (to_tsquery('simple', 'a') || to_tsquery('simple', 'b'))::text = '''a'' | ''b''', 'tsquery ||';
  assert (!! to_tsquery('simple', 'a | b'))::text = '!( ''a'' | ''b'' )', 'tsquery !!';
  assert tsquery_phrase(to_tsquery('simple', 'a'), to_tsquery('simple', 'b'), 3)::text = '''a'' <3> ''b''', 'tsquery_phrase';
  assert to_tsquery('simple', 'a & b') @> to_tsquery('simple', 'a') and not to_tsquery('simple', 'a') @> to_tsquery('simple', 'a & b'), 'tsquery containment';
  assert numnode(to_tsquery('simple', 'a & (b | c)')) = 5, 'numnode';
  assert to_tsvector('simple', 'a b c') @@ to_tsquery('simple', 'a & c') and not to_tsvector('simple', 'a b c') @@ to_tsquery('simple', 'a & d'), '@@';
  assert to_tsvector('simple', 'a b c') @@ phraseto_tsquery('simple', 'a b') and not to_tsvector('simple', 'a b c') @@ phraseto_tsquery('simple', 'a c'), 'phrase adjacency';
  assert to_tsvector('simple', 'a x b') @@ to_tsquery('simple', 'a <2> b') and not to_tsvector('simple', 'a x b') @@ to_tsquery('simple', 'a <-> b'), 'distance operator';
  assert to_tsquery('simple', 'a:*')::text = '''a'':*' and to_tsvector('simple', 'apple') @@ to_tsquery('simple', 'app:*'), 'prefix match';
  assert ts_rank(to_tsvector('simple', 'a b a a'), to_tsquery('simple', 'a')) > ts_rank(to_tsvector('simple', 'a b c d'), to_tsquery('simple', 'a')), 'more occurrences rank higher';
  assert round(ts_rank('{0.1, 0.2, 0.4, 1.0}', setweight(to_tsvector('simple', 'x'), 'A'), to_tsquery('simple', 'x'))::numeric, 2)
       > round(ts_rank('{0.1, 0.2, 0.4, 1.0}', setweight(to_tsvector('simple', 'x'), 'C'), to_tsquery('simple', 'x'))::numeric, 2), 'weight A outranks weight C with explicit weights';
  assert ts_headline('simple', 'one two three four five six', to_tsquery('simple', 'four'), 'StartSel=<, StopSel=>, MaxWords=3, MinWords=2, ShortWord=1') like '%<four>%', 'ts_headline marks the match inside a short window';

  -- websearch syntax
  assert websearch_to_tsquery('simple', 'a b -c "d e" or f')::text = '''a'' & ''b'' & !''c'' & ''d'' <-> ''e'' | ''f''', 'websearch grammar; got ' || websearch_to_tsquery('simple', 'a b -c "d e" or f')::text;
  assert websearch_to_tsquery('simple', '')::text = '', 'empty websearch';
  assert plainto_tsquery('simple', 'a & b | c')::text = '''a'' & ''b'' & ''c''', 'plainto_tsquery ignores operators';

  -- private configuration and dictionary (rolled back)
  execute format('create text search dictionary %I (template = pg_catalog.simple, stopwords = english)', 'tsx_d_' || sfx);
  execute format('create text search configuration %I (copy = pg_catalog.simple)', 'tsx_c_' || sfx);
  execute format('alter text search configuration %I alter mapping for asciiword with %I', 'tsx_c_' || sfx, 'tsx_d_' || sfx);
  assert to_tsvector(('tsx_c_' || sfx)::regconfig, 'The Quick and the Dead')::text = '''dead'':5 ''quick'':2', 'custom stop-word config; got ' || to_tsvector(('tsx_c_' || sfx)::regconfig, 'The Quick and the Dead')::text;
  assert ts_lexize(('tsx_d_' || sfx)::regdictionary, 'THE') = '{}', 'ts_lexize stop word';
  assert ts_lexize(('tsx_d_' || sfx)::regdictionary, 'Foxes') = array['foxes'], 'simple dict lowercases only';

  -- index == seq on a private table
  execute format('create table %I (id int, d text, v tsvector)', t);
  execute format($i$insert into %I select i, w, to_tsvector('english', w) from (
      select i, (array['red apple pie', 'green apples are tasty', 'the quick brown fox', 'foxes jumped over brown fences', 'pie and cake', 'apple orchard', 'quick red cars'])[1 + i %% 7]
             || case when i %% 3 = 0 then ' extra words' else '' end as w from generate_series(1, 210) i) s$i$, t);
  execute format('create index %I on %I using gin (v)', t || '_gin', t);
  execute format('create index %I on %I using gist (v)', t || '_gist', t);
  execute format('analyze %I', t);
  foreach p in array array[
      $q$v @@ to_tsquery('english', 'apple')$q$, $q$v @@ to_tsquery('english', 'apple & pie')$q$, $q$v @@ to_tsquery('english', 'quick <-> brown')$q$,
      $q$v @@ to_tsquery('english', 'fox | cake')$q$, $q$v @@ to_tsquery('english', 'red & !pie')$q$, $q$v @@ to_tsquery('english', 'app:*')$q$,
      $q$v @@ websearch_to_tsquery('english', '"brown fox" or orchard')$q$, $q$v @@ to_tsquery('english', 'extra')$q$]
  loop
    set local enable_seqscan = on; set local enable_bitmapscan = off; set local enable_indexscan = off;
    execute format('select array_agg(id order by id) from (select id from %I where %s offset 0) s', t, p) into a;
    set local enable_seqscan = off; set local enable_bitmapscan = on; set local enable_indexscan = on;
    execute format('select array_agg(id order by id) from (select id from %I where %s offset 0) s', t, p) into b;
    assert a is not null, p || ' matched nothing';
    assert a = b, format('%s: seq %s vs index %s', p, a, b);
  end loop;
  -- fixed counts from the generator (i % 7: 0 red apple pie ... ; 30 each)
  execute format($i$select count(*) from %I where v @@ to_tsquery('english', 'apple')$i$, t) into n;
  assert n = 90, 'apple appears in 3 of 7 phrases x 30 = 90 rows, got ' || n;
  execute format($i$select count(*) from %I where v @@ to_tsquery('english', 'extra & words')$i$, t) into n;
  assert n = 70, 'every third row has extra words: 70, got ' || n;
  -- ts_stat over the private table
  execute format($i$select nentry from ts_stat('select v from %I') where word = 'brown'$i$, t) into n;
  assert n = 60, 'brown occurs in 60 rows (2 phrases x 30), got ' || n;
end $$;
rollback;

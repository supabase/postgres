-- core_fts verify: read-only. (1) the custom configuration and dictionary
-- survived and still behave differently from english; (2) the stored generated
-- tsvectors read back as literals; (3) every query returns its literal id set
-- through the GIN/GiST index AND through a seq scan; (4) rank order (rounded to
-- 2 places, ties broken by id) and headlines. 12 articles.
begin transaction read only;

do $$
declare
  v tsvector;
begin
  assert (select count(*) from ts_core_fts.articles) = 12, 'articles has 12 rows';
  assert (select count(*) from pg_index where indrelid = 'ts_core_fts.articles'::regclass and indisvalid and indisready) = 4,
         'pkey + 2 gin + 1 gist are valid';

  -- custom configuration/dictionary: english stemming, German stop list
  assert exists (select 1 from pg_ts_config c join pg_namespace n on n.oid = c.cfgnamespace
                  where n.nspname = 'ts_core_fts' and c.cfgname = 'ts_core_fts_cfg'), 'ts_core_fts_cfg exists';
  assert exists (select 1 from pg_ts_dict d join pg_namespace n on n.oid = d.dictnamespace
                  where n.nspname = 'ts_core_fts' and d.dictname = 'ts_core_fts_dict'), 'ts_core_fts_dict exists';
  assert to_tsvector('ts_core_fts.ts_core_fts_cfg', 'the cat und die in an dogs')::text = '''cat'':2 ''dog'':7 ''the'':1',
         'custom cfg keeps "the", drops German stop words, stems with english; got ' || to_tsvector('ts_core_fts.ts_core_fts_cfg', 'the cat und die in an dogs')::text;
  assert to_tsvector('english', 'the cat und die in an dogs')::text = '''cat'':2 ''die'':4 ''dog'':7 ''und'':3',
         'english drops english stop words only; got ' || to_tsvector('english', 'the cat und die in an dogs')::text;
  assert ts_lexize('ts_core_fts.ts_core_fts_dict', 'the') = array['the'] and ts_lexize('ts_core_fts.ts_core_fts_dict', 'und') = '{}'
         and ts_lexize('ts_core_fts.ts_core_fts_dict', 'Dogs') = array['dog'], 'ts_lexize through the custom dictionary';

  -- stored generated columns (computed by populate, possibly on another version)
  assert (select tsv::text from ts_core_fts.articles where id = 1)
         = '''brown'':2A,6B ''dog'':12B ''fox'':3A,7B ''jump'':8B ''lazi'':11B ''quick'':1A,5B',
         'tsv of article 1 (weights A title / B body); got ' || (select tsv::text from ts_core_fts.articles where id = 1);
  assert (select tsv::text from ts_core_fts.articles where id = 7) = '''stop'':1A ''word'':2A', 'article 7 body is all stop words';
  assert (select tsv::text from ts_core_fts.articles where id = 3)
         = '''full'':2A,7B ''postgr'':1A ''postgresql'':5B ''search'':4A,9B ''support'':6B ''text'':3A,8B ''tsqueri'':13B ''tsvector'':11B ''type'':14B',
         'article 3 (Postgres stems to postgr, PostgreSQL does not); got ' || (select tsv::text from ts_core_fts.articles where id = 3);
  assert (select tsv::text from ts_core_fts.articles where id = 10) = '''café'':2B ''façad'':5B ''naïv'':4B ''résumé'':3B ''unicod'':1A', 'accents kept';
  assert (select tsv::text from ts_core_fts.articles where id = 12) like '%''bob@example.com'':8B%' , 'email token kept whole';
  assert (select tsv_simple::text from ts_core_fts.articles where id = 7) = '''a'':4 ''an'':5 ''and'':2 ''in'':8 ''of'':6 ''or'':3 ''the'':1 ''to'':7',
         'simple config keeps every word; got ' || (select tsv_simple::text from ts_core_fts.articles where id = 7);
  assert (select tsv_cfg::text from ts_core_fts.articles where id = 7) = '''a'':4 ''and'':2 ''of'':6 ''or'':3 ''the'':1 ''to'':7',
         'custom cfg drops "an" and "in" only; got ' || (select tsv_cfg::text from ts_core_fts.articles where id = 7);
  -- whole-table fingerprints of the stored text and tsvectors (catches any single changed row)
  assert (select md5(string_agg(title || '/' || body, '|' order by id)) from ts_core_fts.articles) = '382ad9518544d0a4b9813ee048a87323', 'fingerprint of title/body text';
  assert (select md5(string_agg(tsv::text, '|' order by id)) from ts_core_fts.articles) = '4eafa1c7ac59783be470bc807f73b628', 'fingerprint of tsv';
  assert (select md5(string_agg(tsv_simple::text, '|' order by id)) from ts_core_fts.articles) = '79d94cbf70d3131b8f2f56fe86c92da7', 'fingerprint of tsv_simple';
  assert (select md5(string_agg(tsv_cfg::text, '|' order by id)) from ts_core_fts.articles) = 'eaca281e27827cf2810042d7ded59cae', 'fingerprint of tsv_cfg';
  -- a stored generated column equals a fresh computation (no drift across upgrades)
  assert not exists (select 1 from ts_core_fts.articles
                      where tsv is distinct from (setweight(to_tsvector('pg_catalog.english', title), 'A') || setweight(to_tsvector('pg_catalog.english', body), 'B'))
                         or tsv_simple is distinct from to_tsvector('pg_catalog.simple', body)
                         or tsv_cfg is distinct from to_tsvector('ts_core_fts.ts_core_fts_cfg', body)),
         'stored tsvectors equal freshly computed ones';

  -- query construction
  assert to_tsquery('english', 'fox & !lazy | (quick <2> dogs)')::text = '''fox'' & !''lazi'' | ''quick'' <2> ''dog''', 'to_tsquery text';
  assert phraseto_tsquery('english', 'The Quick brown')::text = '''quick'' <-> ''brown''', 'phraseto_tsquery drops stop word';
  assert websearch_to_tsquery('english', '"quick brown" -dog fox or hound')::text = '''quick'' <-> ''brown'' & !''dog'' & ''fox'' | ''hound''', 'websearch_to_tsquery';
  assert plainto_tsquery('english', 'fox dog')::text = '''fox'' & ''dog''', 'plainto_tsquery';
  assert ts_rewrite(to_tsquery('english', 'fox & dog'), to_tsquery('english', 'fox'), to_tsquery('english', 'hound | vixen'))::text = '''dog'' & ( ''hound'' | ''vixen'' )', 'ts_rewrite';

  -- ts_headline
  assert (select ts_headline('english', body, to_tsquery('english', 'fox & dog'), 'StartSel=<<, StopSel=>>') from ts_core_fts.articles where id = 1)
         = 'The quick brown <<fox>> jumps over the lazy <<dog>>', 'ts_headline marks stemmed matches';
  assert ts_headline('english', 'The quick brown fox', phraseto_tsquery('english', 'quick brown'), 'StartSel=[, StopSel=]') = 'The [quick] [brown] fox', 'ts_headline phrase';
end $$;

-- index scan == seq scan == literal, for every query
do $$
declare
  q record;
  sql text;
  a int[];
  b int[];
begin
  for q in
    select * from (values
      ('tsv',        $q$to_tsquery('english', 'fox')$q$,                          array[1, 5, 6]),
      ('tsv',        $q$plainto_tsquery('english', 'lazy dogs')$q$,               array[1, 2]),
      ('tsv',        $q$phraseto_tsquery('english', 'quick brown')$q$,            array[1, 6]),
      ('tsv',        $q$to_tsquery('english', 'brown <-> fox')$q$,                array[1]),
      ('tsv',        $q$to_tsquery('english', 'brown <2> fox')$q$,                array[6]),
      ('tsv',        $q$to_tsquery('english', 'text <-> search')$q$,              array[3, 4]),
      ('tsv',        $q$to_tsquery('english', 'full <-> text')$q$,                array[3, 11]),
      ('tsv',        $q$websearch_to_tsquery('english', '"quick brown" -dog')$q$, array[]::int[]),
      ('tsv',        $q$websearch_to_tsquery('english', '"quick brown" -lazy')$q$, array[6]),
      ('tsv',        $q$websearch_to_tsquery('english', 'fox or hound')$q$,       array[1, 5, 6]),
      ('tsv',        $q$to_tsquery('english', 'search:*')$q$,                     array[3, 4]),
      ('tsv',        $q$to_tsquery('english', 'fox & !lazy')$q$,                  array[5, 6]),
      ('tsv',        $q$to_tsquery('english', 'postgres')$q$,                     array[3, 9]),
      ('tsv',        $q$to_tsquery('english', 'postgresql')$q$,                   array[3]),
      ('tsv',        $q$to_tsquery('english', 'fox:A')$q$,                        array[1, 5]),
      ('tsv',        $q$to_tsquery('english', 'fox:B')$q$,                        array[1, 5, 6]),
      ('tsv',        $q$to_tsquery('english', 'fox:AB & dog:B')$q$,               array[1, 6]),
      ('tsv',        $q$to_tsquery('english', 'café')$q$,                         array[10]),
      ('tsv',        $q$to_tsquery('english', 'state-of-the-art')$q$,             array[11]),
      ('tsv',        $q$to_tsquery('english', 'indexing')$q$,                     array[4, 11]),
      ('tsv',        $q$to_tsquery('english', '15.4')$q$,                         array[8]),
      ('tsv',        $q$to_tsquery('english', '100')$q$,                          array[8]),
      ('tsv_simple', $q$to_tsquery('simple', 'the')$q$,                           array[1, 5, 7, 11]),
      ('tsv_simple', $q$to_tsquery('simple', 'dogs')$q$,                          array[2, 6]),
      ('tsv_simple', $q$to_tsquery('simple', 'quick <-> brown')$q$,               array[1, 6]),
      ('tsv_simple', $q$phraseto_tsquery('simple', 'brown quick')$q$,             array[6]),
      ('tsv_simple', $q$to_tsquery('simple', 'postgres | postgresql')$q$,         array[3, 9]),
      ('tsv_simple', $q$to_tsquery('simple', 'example.com')$q$,                   array[12]),
      ('tsv_simple', $q$to_tsquery('simple', 'fox & !lazy')$q$,                   array[5, 6]),
      ('tsv_cfg',    $q$to_tsquery('ts_core_fts.ts_core_fts_cfg', 'the')$q$,      array[1, 5, 7, 11]),
      ('tsv_cfg',    $q$to_tsquery('ts_core_fts.ts_core_fts_cfg', 'and')$q$,      array[3, 4, 6, 7]),
      ('tsv_cfg',    $q$to_tsquery('ts_core_fts.ts_core_fts_cfg', 'dogs')$q$,     array[1, 2, 6]),
      ('tsv_cfg',    $q$to_tsquery('ts_core_fts.ts_core_fts_cfg', 'over')$q$,     array[1])
    ) as v (col, query, expected)
  loop
    sql := format('select coalesce(array_agg(id order by id), ''{}'') from (select id from ts_core_fts.articles where %I @@ %s offset 0) s', q.col, q.query);
    set local enable_seqscan = on; set local enable_bitmapscan = off; set local enable_indexscan = off;
    execute sql into a;
    set local enable_seqscan = off; set local enable_bitmapscan = on; set local enable_indexscan = on;
    execute sql into b;
    assert a = q.expected, format('%s @@ %s: seq scan gave %s, expected %s', q.col, q.query, a, q.expected);
    assert b = q.expected, format('%s @@ %s: index scan gave %s, expected %s', q.col, q.query, b, q.expected);
  end loop;
end $$;

-- ranking: assert order of (rounded rank desc, id), never raw floats
do $$
declare
  a int[];
begin
  select array_agg(id order by round(r::numeric, 2) desc, id) into a from (
    select id, ts_rank('{0.1, 0.2, 0.4, 1.0}', tsv, to_tsquery('english', 'fox')) r
      from ts_core_fts.articles where tsv @@ to_tsquery('english', 'fox')) s;
  assert a = array[1, 5, 6], 'fox: title (A) hits outrank the body-only hit; got ' || a::text;
  select array_agg(id order by round(r::numeric, 2) desc, id) into a from (
    select id, ts_rank('{0.1, 0.2, 0.4, 1.0}', tsv, to_tsquery('english', 'search')) r
      from ts_core_fts.articles where tsv @@ to_tsquery('english', 'search')) s;
  assert a = array[4, 3], 'search: article 4 (more matches) before 3; got ' || a::text;
  select array_agg(id order by round(r::numeric, 2) desc, id) into a from (
    select id, ts_rank('{0.1, 0.2, 0.4, 1.0}', tsv, to_tsquery('english', 'quick | dog')) r
      from ts_core_fts.articles where tsv @@ to_tsquery('english', 'quick | dog')) s;
  assert a = array[1, 2, 6], 'quick | dog order; got ' || a::text;
  select array_agg(id order by round(r::numeric, 2) desc, id) into a from (
    select id, ts_rank_cd('{0.1, 0.2, 0.4, 1.0}', tsv, to_tsquery('english', 'quick & brown')) r
      from ts_core_fts.articles where tsv @@ to_tsquery('english', 'quick & brown')) s;
  assert a = array[1, 6], 'ts_rank_cd quick & brown order; got ' || a::text;
end $$;

commit;

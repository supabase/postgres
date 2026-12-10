-- ext_pgroonga verify: read-only; fails unless populate's rows and the four
-- PGroonga indexes are usable and return the right rows. Each query runs with
-- index paths only; (count, sum(id)) must equal a literal. Where PGroonga's
-- plain-function fallback has the same semantics as the index (default
-- tokenizer, no prefix/normalizer/MeCab involvement), the sequential-scan
-- result must also be identical. For the others the index result IS the
-- specification and the sequential scan is deliberately not compared:
--   * TokenMecab segments Japanese into words ('京都' does not match '東京都');
--     a substring seq scan finds more rows (34 vs 18);
--   * the &= index applies the default normalizer (case-insensitive); the
--     seq-scan fallback is case-sensitive;
--   * prefix queries ('repli*') are only understood by the index.
-- Scores come only from an index scan (a seq scan reports 0), so pgroonga_score
-- > 0 doubles as proof the index scan ran. Plans are never asserted.
begin transaction read only;
set local search_path = ts_ext_pgroonga, extensions, public;

do $$
declare
  q record;
  sql text;
  n bigint;
  s bigint;
  n2 bigint;
  s2 bigint;
  a bigint[];
begin
  assert (select count(*) from ts_ext_pgroonga.docs) = 120, 'docs has 120 rows';
  assert (select title from ts_ext_pgroonga.docs where id = 104) = 'café', 'row 104';
  assert (select ja from ts_ext_pgroonga.docs where id = 107) = '東京は日本の首都です', 'Japanese text round-trips';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam
          where i.indrelid = 'ts_ext_pgroonga.docs'::regclass and i.indisvalid and i.indisready and am.amname = 'pgroonga'
            and c.relname in ('docs_body_roonga', 'docs_ja_mecab_roonga', 'docs_title_roonga', 'docs_tags_roonga')) = 4,
         'four PGroonga indexes are valid and ready';
  assert (select count(*) from pg_class c where c.oid = 'ts_ext_pgroonga.docs_ja_mecab_roonga'::regclass
            and c.reloptions @> array['tokenizer=TokenMecab']) = 1, 'the MeCab tokenizer option is still on the index';

  for q in
    select * from (values
      -- label, predicate, count, sum(id), compare with seq scan?
      ('term',                 $q$body &@~ 'pgroonga'$q$,                       20, 970,  true),
      ('and + not',            $q$body &@~ 'full text search -vector'$q$,       16, 968,  true),
      ('or',                   $q$body &@~ 'reliable OR scalable'$q$,           50, 2500, true),
      ('and',                  $q$body &@~ 'postgresql reliable'$q$,            5,  225,  true),
      ('&@ keyword',           $q$body &@ 'recovery'$q$,                        14, 693,  true),
      ('needle',               $q$body &@~ 'needle'$q$,                         2,  203,  true),
      ('phrase',               $q$body &@~ '"full text search"'$q$,             15, 851,  true),
      ('accent kept distinct', $q$body &@~ 'café'$q$,                           1,  104,  true),
      ('array element',        $q$tags &@ 'red'$q$,                             33, 1683, true),
      ('array query',          $q$tags &@~ 'db green'$q$,                       9,  468,  true),
      ('symbols',              $q$body &@ 'C++'$q$,                             1,  119,  true),
      ('ja bigram-ish 全文検索',$q$ja &@~ '全文検索'$q$,                         34, 1783, true),
      ('ja 検索',              $q$ja &@~ '検索'$q$,                             35, 1900, true),
      ('ja カタカナ',          $q$ja &@~ 'タワー'$q$,                           18, 993,  true),
      ('ja mecab 東京',        $q$ja &@~ '東京'$q$,                             35, 1916, true),
      ('ja mecab 京都 words',  $q$ja &@~ '京都'$q$,                             18, 958,  false),
      ('prefix (index only)',  $q$body &@~ 'repli*'$q$,                         14, 679,  false),
      ('term case-folded',     $q$title &= 'title 7'$q$,                        1,  7,    false),
      ('term exact',           $q$title &= 'Exact Term'$q$,                     2,  229,  false),
      ('term needs whole',     $q$title &= 'Title'$q$,                          0,  null, false)
    ) as v (label, pred, expected_n, expected_sum, vs_seq)
  loop
    sql := 'select count(*), sum(id) from ts_ext_pgroonga.docs where ' || q.pred;
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute sql into n, s;
    assert n = q.expected_n and s is not distinct from q.expected_sum,
           format('%s: index scan returned count %s sum %s, expected %s and %s', q.label, n, s, q.expected_n, q.expected_sum);
    if q.vs_seq then
      perform set_config('enable_seqscan', 'on', true);
      perform set_config('enable_indexscan', 'off', true);
      perform set_config('enable_bitmapscan', 'off', true);
      execute sql into n2, s2;
      assert n2 = n and s2 is not distinct from s,
             format('%s: seq scan count %s sum %s differs from index scan %s and %s', q.label, n2, s2, n, s);
    end if;
  end loop;

  -- the two MeCab-sensitive differences, pinned as facts about the index
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  assert (select count(*) from ts_ext_pgroonga.docs where ja &@~ '京都' and ja like '%東京都%') = 0,
         'MeCab index: 京都 must not match 東京都 (word segmentation)';
  assert (select array_agg(id order by id) from ts_ext_pgroonga.docs where title &= 'exact term') = '{114,115}',
         'term index is case-insensitive: &= matches both Exact Term and exact term';

  -- scoring: more occurrences score higher; a nonzero score proves an index scan
  select array_agg(sc order by id) into a from (
    select id, pgroonga_score(tableoid, ctid)::bigint as sc from ts_ext_pgroonga.docs where body &@~ 'needle') s;
  assert a[1] > 0 and a[2] > a[1], 'needle score: 3 occurrences must outscore 1, got ' || a::text;
  assert (select id from ts_ext_pgroonga.docs where body &@~ 'needle' order by pgroonga_score(tableoid, ctid) desc limit 1) = 102,
         'highest-scoring needle row is 102';
end $$;

commit;

-- ext_pgroonga populate: 120 deterministic documents. Rows 1-100 are generated
-- from fixed word lists (English body, a Japanese phrase, tags); rows 101-120
-- are hand-written to pin scoring, Japanese segmentation and exact-term
-- behavior.
insert into ts_ext_pgroonga.docs (id, title, body, ja, tags)
select i,
  'Title ' || i,
  (array['PostgreSQL', 'PGroonga', 'Supabase', 'Groonga', 'Postgres'])[i % 5 + 1] || ' is a '
    || (array['fast', 'reliable', 'flexible', 'scalable'])[i % 4 + 1] || ' system for '
    || (array['full text search', 'vector search', 'row level security', 'logical replication', 'point in time recovery', 'connection pooling', 'edge functions'])[i % 7 + 1] || '.',
  (array['東京都に住んでいます', '大阪で働いています', '京都の寺を訪れた', '日本語の全文検索を試す', '東京タワーに登った', '全文検索エンジンを使う'])[i % 6 + 1],
  array[(array['db', 'search', 'auth', 'storage'])[i % 4 + 1], (array['red', 'green', 'blue'])[i % 3 + 1]]
from generate_series(1, 100) as s (i);

insert into ts_ext_pgroonga.docs (id, title, body, ja, tags) values
  (101, 'Needle once',   'a haystack with a single needle inside',                          '針が一本ある',                 array['pin']),
  (102, 'Needle thrice', 'needle needle needle: three needles in one haystack',             '針針針',                       array['pin', 'pin']),
  (103, 'Cafe',          'Cafe au lait and the CAFE menu',                                  '喫茶店でコーヒーを飲む',       array['food']),
  (104, 'café',          'un café noir, s''il vous plaît',                                  'カフェでケーキを食べる',       array['food']),
  (105, 'zurich',        'Zürich is in Switzerland',                                        'チューリッヒはスイスにある',   array['city']),
  (106, 'Zürich',        'zurich and Zürich are normalized together',                       'スイスの都市',                 array['city']),
  (107, 'Tokyo',         'Tokyo is the capital of Japan',                                   '東京は日本の首都です',         array['city', 'jp']),
  (108, 'Kyoto',         'Kyoto was the capital of Japan',                                  '京都は昔の首都だった',         array['city', 'jp']),
  (109, 'Tokyo tower',   'Tokyo tower is 333 metres tall',                                  '東京タワーは333メートル',      array['city', 'jp', 'tower']),
  (110, 'alpha beta',    'alpha beta gamma delta',                                          'アルファ ベータ',              array['greek']),
  (111, 'alpha',         'alpha only',                                                      'アルファのみ',                 array['greek']),
  (112, 'beta',          'beta only',                                                       'ベータのみ',                   array['greek']),
  (113, 'gamma',         'gamma only',                                                      'ガンマのみ',                   array['greek']),
  (114, 'Exact Term',    'the title of this row is matched exactly',                        '完全一致',                     array['exact']),
  (115, 'exact term',    'the title of this row differs only by case',                      '大文字小文字',                 array['exact']),
  (116, 'full text search', 'multi word phrase: full text search',                          '全文検索',                     array['phrase']),
  (117, 'search text full', 'multi word phrase reversed: search text full',                 '検索全文',                     array['phrase']),
  (118, 'empty tags',    'a document without tags',                                         'タグなし',                     array[]::text[]),
  (119, 'punctuation',   'C++ and C# and .NET: symbols & punctuation!',                     '記号：、。！',                 array['c++', 'c#']),
  (120, 'long',          repeat('lorem ipsum dolor sit amet ', 20) || 'consectetur',        '長い文章' || repeat('あ', 50) || '終',   array['long']);

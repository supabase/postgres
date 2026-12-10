-- core_fts populate: 12 short documents chosen to exercise stemming, stop
-- words, phrases, numbers, accents, hyphenated words and URLs/emails.
insert into ts_core_fts.articles (id, title, body) values
  (1,  'Quick brown fox',            'The quick brown fox jumps over the lazy dog'),
  (2,  'Lazy dogs',                  'Dogs are lazy animals that sleep all day'),
  (3,  'Postgres full text search',  'PostgreSQL supports full text search with tsvector and tsquery types'),
  (4,  'Searching text',             'Search engines index text; searching and searched are stemmed to search'),
  (5,  'Fox and hound',              'The fox ran from the hound across the field'),
  (6,  'Phrase test',                'quick brown dogs and a brown quick fox'),
  (7,  'Stop words',                 'the and or a an of to in'),
  (8,  'Numbers',                    'Version 15.4 released 2024-03-10 with 100 fixes'),
  (9,  'Mixed Case',                 'POSTGRES Postgres postgres'),
  (10, 'Unicode',                    'Café résumé naïve façade'),
  (11, 'Hyphen',                     'state-of-the-art full-text indexing'),
  (12, 'URLs',                       'visit https://example.com/path?q=1 or mail bob@example.com');

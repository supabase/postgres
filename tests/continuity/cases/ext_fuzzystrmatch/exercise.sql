-- ext_fuzzystrmatch exercise: string-distance and phonetic functions with literal answers; no tables.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'fuzzystrmatch') as need \gset
\if :need
do $$
begin
  create extension if not exists fuzzystrmatch schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_fuzzystrmatch_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

do $$
begin
  assert levenshtein('kitten', 'sitting') = 3, 'levenshtein(kitten,sitting) = 3';
  assert levenshtein('kitten', 'sitting', 1, 1, 2) = 5, 'levenshtein with costs ins=1 del=1 sub=2';
  assert levenshtein('', 'abc') = 3 and levenshtein('abc', 'abc') = 0, 'levenshtein edge cases';
  assert levenshtein_less_equal('kitten', 'sitting', 1) = 2, 'levenshtein_less_equal returns a value above the bound once exceeded';
  assert soundex('Robert') = 'R163' and soundex('Rupert') = 'R163', 'soundex Robert/Rupert';
  assert soundex('Tymczak') = 'T522', 'soundex Tymczak';
  assert difference('Anne', 'Ann') = 4, 'difference(Anne,Ann) = 4';
  assert difference('Anne', 'Zebra') <= 1, 'difference of dissimilar names is small';
  assert metaphone('Thompson', 10) = '0MPSN', 'metaphone(Thompson)';
  assert dmetaphone('Smith') = 'SM0' and dmetaphone_alt('Smith') = 'XMT', 'dmetaphone(Smith) primary and alternate';
end $$;
rollback;

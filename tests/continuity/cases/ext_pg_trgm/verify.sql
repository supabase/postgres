-- ext_pg_trgm verify: read-only; fails unless populate's rows and setup's GIN
-- and GiST trigram indexes are intact. Every predicate is evaluated twice per
-- index (index paths only, then sequential scan only) and the id sets must be
-- equal; the sequential-scan result must also match a literal count. Plans are
-- never asserted. Similarity thresholds are set explicitly so the % family of
-- operators does not depend on a default. Distances are rounded.
begin transaction read only;
set local search_path = ts_ext_pg_trgm, extensions, public;

do $$
declare
  q record;
  col text;
  sql text;
  a bigint[];
  b bigint[];
  da numeric[];
  db numeric[];
begin
  assert (select count(*) from ts_ext_pg_trgm.words) = 260, 'words has 260 rows';
  assert (select s from ts_ext_pg_trgm.words where id = 1) = 'Postgres', 'row 1';
  assert (select g from ts_ext_pg_trgm.words where id = 49) = 'Postgres_2', 'row 49';
  assert (select count(*) from ts_ext_pg_trgm.words where g <> s) = 0, 'g and s are identical everywhere';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid
          where i.indrelid = 'ts_ext_pg_trgm.words'::regclass and i.indisvalid and i.indisready
            and c.relname in ('words_g_gin', 'words_s_gist')) = 2,
         'GIN and GiST trigram indexes are valid and ready';

  -- scalar functions
  assert round(similarity('word', 'two words')::numeric, 3) = 0.364, 'similarity(word, two words) = 0.364, got ' || similarity('word', 'two words');
  assert round(word_similarity('word', 'two words')::numeric, 3) = 0.800, 'word_similarity(word, two words) = 0.8, got ' || word_similarity('word', 'two words');
  assert show_trgm('cat')::text = '{"  c"," ca","at ",cat}', 'show_trgm(cat) = ' || show_trgm('cat');

  perform set_config('pg_trgm.similarity_threshold', '0.4', true);
  perform set_config('pg_trgm.word_similarity_threshold', '0.6', true);
  perform set_config('pg_trgm.strict_word_similarity_threshold', '0.5', true);

  for q in
    select * from (values
      ('like infix',        $q${c} like '%gres%'$q$,                20),
      ('like prefix',       $q${c} like 'Post%'$q$,                 20),
      ('ilike infix',       $q${c} ilike '%SUPA%'$q$,               20),
      ('like escaped _',    $q${c} like '%\_3'$q$,                  24),
      ('regex anchored',    $q${c} ~ '^(post|data)'$q$,             20),
      ('regex icase',       $q${c} ~* 'toki?o'$q$,                  10),
      ('regex suffix',      $q${c} ~ 'fox$'$q$,                      3),
      ('similarity %',      $q${c} % 'postgre'$q$,                  21),
      ('word_similarity',   $q$'quick' <% {c}$q$,                    6),
      ('word_sim commuted', $q${c} %> 'quick'$q$,                    6),
      ('strict word_sim',   $q$'brown fox' <<% {c}$q$,               7),
      ('equality',          $q${c} = 'datum'$q$,                     1),
      ('cjk infix',         $q${c} like '%本語%'$q$,                10),
      ('one char (no trgm)',$q${c} like '%東%'$q$,                  10),
      ('ilike accents',     $q${c} ilike '%zür%'$q$,                10),
      ('ilike short',       $q${c} ilike '%caf%'$q$,                30)
    ) as v (label, pred, expected)
  loop
    foreach col in array array['g', 's'] loop
      sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_pg_trgm.words where '
             || replace(q.pred, '{c}', col);
      perform set_config('enable_seqscan', 'off', true);
      perform set_config('enable_indexscan', 'on', true);
      perform set_config('enable_bitmapscan', 'on', true);
      execute sql into b;
      perform set_config('enable_seqscan', 'on', true);
      perform set_config('enable_indexscan', 'off', true);
      perform set_config('enable_bitmapscan', 'off', true);
      execute sql into a;
      assert a = b, format('%s on %s: index scan %s differs from seq scan %s', q.label, col, b, a);
      assert cardinality(a) = q.expected,
             format('%s on %s: expected %s rows, got %s', q.label, col, q.expected, cardinality(a));
    end loop;
  end loop;

  -- GiST nearest-neighbour: ordering by <-> via the index equals sort of seq scan
  perform set_config('enable_seqscan', 'off', true);
  perform set_config('enable_indexscan', 'on', true);
  perform set_config('enable_bitmapscan', 'on', true);
  select array_agg(d) into db from (select round((s <-> 'postgres')::numeric, 4) as d from ts_ext_pg_trgm.words order by s <-> 'postgres' limit 12) x;
  perform set_config('enable_seqscan', 'on', true);
  perform set_config('enable_indexscan', 'off', true);
  perform set_config('enable_bitmapscan', 'off', true);
  select array_agg(d) into da from (select round((s <-> 'postgres')::numeric, 4) as d from ts_ext_pg_trgm.words order by s <-> 'postgres' limit 12) x;
  assert da = db, format('<-> nearest 12: index distances %s differ from seq %s', db, da);
  assert da[1] = 0 and da[2] = 0.1818 and da[10] = 0.1818 and da[11] = 0.3333,
         'nearest distances to postgres: expected 0, nine of 0.1818, then 0.3333, got ' || da::text;
end $$;

commit;

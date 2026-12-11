-- core_text_indexes verify: read-only; fails unless populate's rows and
-- setup's indexes are intact and every index still agrees with a sequential
-- scan. Under the database default collation (or any libc/ICU collation) no
-- order is asserted as a literal, because it may legitimately change; instead
-- an index-order scan must equal a seq scan + sort, which is what exposes a
-- stale index. Plans are never asserted (they vary by version). Under COLLATE "C" (fixed everywhere) literal orders are asserted.
-- Optional indexes (ICU, libc) are checked only if setup created them.
begin transaction read only;

do $$
declare
  c_order constant text[] :=
array[
    ' space', '-dash', '.dot', '1', '10', '100',
    '2', 'A', 'A1', 'AB', 'APPLE', 'Ab',
    'Apple', 'Apple10', 'Apple_pie', 'B', 'BANANA', 'Banana',
    'CAFÉ', 'Cafe', 'Café', 'E', 'Eb', 'I',
    'Naive', 'Nandu', 'Naïve', 'Omega', 'RESUME', 'Resume',
    'Résumé', 'Strasse', 'X1', 'Z', 'ZEBRA', 'ZZ',
    'Zebra', 'Zz', '_underscore', 'a', 'a b', 'a,b',
    'a-b', 'a.b', 'a1', 'a10', 'a2', 'aB',
    'a_b', 'ab', 'apple', 'apple pie', 'apple-pie', 'apple1',
    'apple10', 'apple2', 'apple_pie', 'applepie', 'b', 'banana',
    'banána', 'bañana', 'cafe', 'cafe' || chr(769) || '', 'café', 'e',
    'ea', 'eb', 'i', 'naive', 'nandu', 'naïve',
    'oeuvre', 'omega', 'resume', 'resumé', 'résumé', 'strasse',
    'straße', 'x1', 'x10', 'x2', 'z', 'zebra',
    'zz', 'Äpple', 'É', 'Éa', 'äpple', 'é',
    'éa', 'ñandú', 'Œuvre', 'œuvre', 'Ωmega', 'ωmega'];
  t constant text := 'ts_core_text_indexes.words';
  a text[];
  b text[];
  n bigint;
  q record;
  sql text;
begin
  -- rows
  assert (select count(*) from ts_core_text_indexes.words) = 96, 'words has 96 rows';
  assert (select count(distinct word) from ts_core_text_indexes.words) = 96, 'all words distinct';
  assert (select count(*) from ts_core_text_indexes.words where tag > 0) = 37, 'variant count';
  assert (select word from ts_core_text_indexes.words where id = 1) = 'apple', 'first word';
  assert (select count(*) from ts_core_text_indexes.words where word = 'cafe' || chr(769)) = 1, 'decomposed cafe exists';

  -- indexes exist, are valid and ready
  assert (select count(*) from pg_index
          where indrelid = t::regclass and indisvalid and indisready
            and indexrelid::regclass::text in (
              'ts_core_text_indexes.words_pkey', 'ts_core_text_indexes.words_word_idx',
              'ts_core_text_indexes.words_c_idx', 'ts_core_text_indexes.words_pat_idx',
              'ts_core_text_indexes.words_lower_key', 'ts_core_text_indexes.words_grp_word_idx')) = 6,
         'six core indexes are valid and ready';
  assert (select indisunique from pg_index where indexrelid = 'ts_core_text_indexes.words_lower_key'::regclass),
         'lower(word) index is unique';
  assert (select count(*) from pg_index where indrelid = t::regclass and not (indisvalid and indisready)) = 0,
         'no invalid or not-ready index on words';

  -- literal orders under "C": seq/sort and the "C" index agree with the literal
  set local enable_indexscan = off; set local enable_indexonlyscan = off; set local enable_bitmapscan = off; set local enable_seqscan = on;
  select array_agg(word order by word collate "C") into a from ts_core_text_indexes.words;
  assert a = c_order, format('"C" order via seq scan was %s', a);
  set local enable_seqscan = off; set local enable_indexscan = on; set local enable_indexonlyscan = on; set local enable_bitmapscan = on;
  select array_agg(word) into b from (select word from ts_core_text_indexes.words order by word collate "C" offset 0) s;
  assert b = c_order, format('"C" order via the "C" index was %s', b);

  -- ICU: only when the index exists; a robust subset of the root collation order
  if to_regclass('ts_core_text_indexes.words_word_icu_idx') is not null then
    select array_agg(word order by word collate "und-x-icu") into a from ts_core_text_indexes.words
     where word in ('apple', 'Apple', 'APPLE', 'äpple', 'Äpple', 'banana', 'Banana', 'cafe', 'café', 'Café', '1', '10', '100', '2');
    assert a = array['1', '10', '100', '2', 'apple', 'Apple', 'APPLE', 'äpple', 'Äpple', 'banana', 'Banana', 'cafe', 'café', 'Café'],
           format('und-x-icu order of the stable subset was %s', a);
  end if;

  -- every index returns what a seq scan returns, for equality, range, prefix and ordered scans
  for q in
    select * from (values
      -- label, index (first alternative must exist, else skipped), predicate, order expression, expected row count (null: collation dependent)
      ('default eq',      'words_word_idx|words_pat_idx', $q$word = 'apple'$q$,                                   $q$(word || '') $q$, 1),
      ('default range',   'words_word_idx',               $q$word >= 'b' and word < 'cafe'$q$,                    $q$(word || '') $q$, null),
      ('default gt',      'words_word_idx',               $q$word > 'Z'$q$,                                       $q$(word || '') $q$, null),
      ('default lt',      'words_word_idx',               $q$word < 'apple10'$q$,                                 $q$(word || '') $q$, null),
      ('default ordered', 'words_word_idx',               $q$true$q$,                                             $q$word$q$,          96),
      ('C range',         'words_c_idx',                  $q$word collate "C" >= 'B' and word collate "C" < 'a'$q$, $q$(word || '') collate "C"$q$, 24),
      ('C eq',            'words_c_idx',                  $q$word collate "C" = 'Apple'$q$,                       $q$(word || '') collate "C"$q$, 1),
      ('C gt',            'words_c_idx',                  $q$word collate "C" > 'z'$q$,                           $q$(word || '') collate "C"$q$, null),
      ('C ordered',       'words_c_idx',                  $q$true$q$,                                             $q$word collate "C"$q$, 96),
      ('like ap%',        'words_pat_idx|words_word_idx', $q$word like 'ap%'$q$,                                  $q$(word || '') collate "C"$q$, 8),
      ('like Ap%',        'words_pat_idx|words_word_idx', $q$word like 'Ap%'$q$,                                  $q$(word || '') collate "C"$q$, 3),
      ('like caf%',       'words_pat_idx|words_word_idx', $q$word like 'caf%'$q$,                                 $q$(word || '') collate "C"$q$, 3),
      ('like a-%',        'words_pat_idx|words_word_idx', $q$word like 'a-%'$q$,                                  $q$(word || '') collate "C"$q$, 1),
      ('lower eq',        'words_lower_key',              $q$lower(word) = 'apple'$q$,                            $q$(word || '') collate "C"$q$, 3),
      ('lower eq zebra',  'words_lower_key',              $q$lower(word) = 'zebra'$q$,                            $q$(word || '') collate "C"$q$, 3),
      ('lower range',     'words_lower_key',              $q$lower(word) >= 'a' and lower(word) < 'b'$q$,         $q$(word || '') collate "C"$q$, null),
      ('multi eq',        'words_grp_word_idx',           $q$grp = 1 and word = 'apple'$q$,                       $q$(word || '') collate "C"$q$, 1),
      ('multi range',     'words_grp_word_idx',           $q$grp = 2 and word >= 'b'$q$,                          $q$(word || '') collate "C"$q$, null),
      ('multi ordered',   'words_grp_word_idx',           $q$grp = 3$q$,                                          $q$word$q$,          19),
      ('icu range',       'words_word_icu_idx',           $q$word collate "und-x-icu" >= 'b' and word collate "und-x-icu" < 'cafe'$q$, $q$(word || '') collate "C"$q$, null),
      ('icu ordered',     'words_word_icu_idx',           $q$true$q$,                                             $q$word collate "und-x-icu"$q$, 96),
      ('libc range',      'words_word_libc_idx',          $q$word collate "en_US.utf8" >= 'b' and word collate "en_US.utf8" < 'cafe'$q$, $q$(word || '') collate "C"$q$, null),
      ('libc ordered',    'words_word_libc_idx',          $q$true$q$,                                             $q$word collate "en_US.utf8"$q$, 96)
    ) as v (label, idx, pred, ord, expected)
    where to_regclass('ts_core_text_indexes.' || split_part(v.idx, '|', 1)) is not null
  loop
    sql := format('select array_agg(word) from (select word from %s where %s order by %s offset 0) s', t, q.pred, q.ord);

    -- sequential scan + sort
    set local enable_indexscan = off; set local enable_indexonlyscan = off; set local enable_bitmapscan = off; set local enable_seqscan = on;
    execute sql into a;

    -- index scan
    set local enable_seqscan = off; set local enable_indexscan = on; set local enable_indexonlyscan = on; set local enable_bitmapscan = on;
    execute sql into b;

    assert a is not null and cardinality(a) > 0, format('%s: returned no rows', q.label);
    assert a = b, format('%s: index scan %s differs from seq scan %s', q.label, b, a);
    assert q.expected is null or cardinality(a) = q.expected,
           format('%s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;
end $$;

commit;

-- core_text_indexes exercise: self-contained. Builds indexes over existing rows
-- of a table of its own and checks index scans against seq scans and "C" order
-- against a literal expectation; uses nothing from setup/populate. Rolled back;
-- safe to run concurrently (names carry the backend pid).
begin;
do $$
declare
  t text := 'tsx_core_text_indexes_' || pg_backend_pid();
  expected text[];
  a text[];
  b text[];
  sql text;
  p text;
  n bigint;
begin
  execute format('create table %I (id serial primary key, word text not null, tag int not null)', t);
  execute format($i$insert into %I (word, tag)
    select 'w' || lpad(i::text, 3, '0'), 0 from generate_series(1, 50) s (i)
    union all select 'W' || lpad(i::text, 3, '0'), 1 from generate_series(1, 50) s (i)
    union all select * from (values ('ea', 0), ('eb', 0), ('Éa', 0), ('éa', 1)) as v (w, tg)$i$, t);
  execute format('create index %I on %I (word)', t || '_w', t);                          -- over existing rows
  execute format('create index %I on %I (word collate "C")', t || '_c', t);
  execute format('create index %I on %I (word text_pattern_ops)', t || '_p', t);
  execute format('create unique index %I on %I (lower(word), tag)', t || '_l', t);
  execute format('analyze %I', t);

  -- literal "C" order: uppercase, then ea/eb, then lowercase, then multibyte (byte order)
  expected := array(select 'W' || lpad(i::text, 3, '0') from generate_series(1, 50) s (i) order by i)
           || array['ea', 'eb']
           || array(select 'w' || lpad(i::text, 3, '0') from generate_series(1, 50) s (i) order by i)
           || array['Éa', 'éa'];
  execute format('select array_agg(word order by word collate "C") from %I', t) into a;
  assert a = expected, format('"C" order via sort was %s', a);

  execute 'set local enable_seqscan = off';
  execute format('select array_agg(word) from (select word from %I order by word collate "C" offset 0) s', t) into a;
  assert a = expected, format('"C" order via the index was %s', a);

  -- each query: index scan equals seq scan
  foreach p in array array[
    $q$word >= 'w010' and word < 'w020'$q$,
    $q$word collate "C" >= 'W040' and word collate "C" < 'ea'$q$,
    $q$word = 'w007'$q$,
    $q$word like 'w04%'$q$,
    $q$lower(word) = 'w025'$q$,
    $q$lower(word) >= 'w030'$q$]
  loop
    sql := format('select array_agg(word) from (select word from %I where %s order by (word || '''') collate "C" offset 0) s', t, p);
    execute 'set local enable_seqscan = off';
    execute 'set local enable_indexscan = on';
    execute 'set local enable_bitmapscan = on';
    execute sql into a;
    execute 'set local enable_seqscan = on';
    execute 'set local enable_indexscan = off';
    execute 'set local enable_bitmapscan = off';
    execute sql into b;
    assert a is not null, format('%s returned nothing', p);
    assert a = b, format('%s: index scan %s differs from seq scan %s', p, a, b);
  end loop;
  execute 'set local enable_seqscan = on';
  execute 'set local enable_indexscan = on';
  execute 'set local enable_bitmapscan = on';

  -- fixed counts, and the unique expression index
  execute format($q$select count(*) from %I where word like 'w04%%'$q$, t) into n;
  assert n = 10, format('prefix count was %s, expected 10', n);
  begin
    execute format($q$insert into %I (word, tag) values ('W001', 1)$q$, t);
    raise exception 'unique index should have rejected a duplicate lower(word), tag';
  exception when unique_violation then null;
  end;
end $$;
rollback;

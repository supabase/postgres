-- ext_bloom verify: read-only; fails unless populate's rows and both bloom
-- indexes are intact. Bloom signatures are lossy (false positives), so the
-- only correct behaviour is that the heap recheck removes them: every
-- predicate is run with index paths only and with sequential scan only, the id
-- sets must be equal, and the count must match a literal. The index options
-- are checked too: losing length/colN in a transition would change signature
-- sizes silently. Plans are never asserted.
begin transaction read only;
set local search_path = ts_ext_bloom, extensions, public;

do $$
declare
  q record;
  sql text;
  a bigint[];
  b bigint[];
begin
  assert (select count(*) from ts_ext_bloom.t) = 3000, 't has 3000 rows';
  assert (select count(distinct s) from ts_ext_bloom.t) = 40, '40 distinct text values';
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam
          where i.indrelid = 'ts_ext_bloom.t'::regclass and i.indisvalid and i.indisready and am.amname = 'bloom'
            and c.relname in ('t_bloom_wide', 't_bloom_default')) = 2,
         'both bloom indexes are valid and ready';
  assert (select reloptions @> array['length=80', 'col1=3', 'col2=3', 'col3=2', 'col4=2', 'col5=2', 'col6=2', 'col7=4']
          from pg_class where oid = 'ts_ext_bloom.t_bloom_wide'::regclass),
         'wide bloom index keeps its options, got ' || (select reloptions::text from pg_class where oid = 'ts_ext_bloom.t_bloom_wide'::regclass);

  for q in
    select * from (values
      ('one column',             $q$a = 3$q$,                                                                  429),
      ('two columns',            $q$a = 3 and b = 5$q$,                                                        39),
      ('three columns',          $q$a = 3 and b = 5 and c = 7$q$,                                              3),
      ('four columns',           $q$a = 3 and b = 5 and c = 7 and d = 11$q$,                                   1),
      ('six int columns, none',  $q$a = 3 and b = 5 and c = 7 and d = 11 and e = 13 and f = 17$q$,             0),
      ('text only',              $q$s = 'val-7'$q$,                                                            75),
      ('text and int',           $q$s = 'val-7' and a = 0$q$,                                                  11),
      ('middle columns',         $q$c = 4 and e = 9$q$,                                                        12),
      ('last int and text',      $q$f = 5 and s = 'val-5'$q$,                                                  4),
      ('all seven columns',       $q$a = 1 and b = 1 and c = 1 and d = 1 and e = 1 and f = 1 and s = 'val-1'$q$, 1),
      ('seven columns, none',    $q$a = 3 and b = 5 and c = 7 and d = 11 and e = 13 and f = 17 and s = 'val-0'$q$, 0),
      ('value outside domain',   $q$a = 99$q$,                                                                 0),
      ('empty text',             $q$s = ''$q$,                                                                 0),
      ('equality plus id filter',$q$a = 2 and b = 2 and id > 1500$q$,                                          19),
      ('equality plus expression',$q$a = 5 and (b + c) = 10$q$,                                                33),
      ('text, last value',       $q$s = 'val-39' and a = 6$q$,                                                 10),
      ('or of conjunctions',     $q$(a = 1 and b = 1) or (a = 2 and b = 2)$q$,                                78),
      ('in list',                $q$a in (1, 2) and b = 3$q$,                                                  78)
    ) as v (label, pred, expected)
  loop
    sql := 'select coalesce(array_agg(id order by id), ''{}'') from ts_ext_bloom.t where ' || q.pred;
    perform set_config('enable_seqscan', 'off', true);
    perform set_config('enable_indexscan', 'on', true);
    perform set_config('enable_bitmapscan', 'on', true);
    execute sql into b;
    perform set_config('enable_seqscan', 'on', true);
    perform set_config('enable_indexscan', 'off', true);
    perform set_config('enable_bitmapscan', 'off', true);
    execute sql into a;
    assert a = b, format('%s: index scan %s differs from seq scan %s', q.label, b, a);
    assert cardinality(a) = q.expected,
           format('%s: expected %s rows, got %s', q.label, q.expected, cardinality(a));
  end loop;
end $$;

commit;

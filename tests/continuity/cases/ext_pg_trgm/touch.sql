-- ext_pg_trgm touch: writes through the existing GIN and GiST indexes, checks
-- that index-only-path lookups see the changes (and agree with seq scans), then
-- rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_pg_trgm, extensions, public;

do $$
declare
  q record;
  col text;
  sql text;
  a bigint[];
  b bigint[];
begin
  perform set_config('pg_trgm.similarity_threshold', '0.4', true);

  insert into ts_ext_pg_trgm.words (id, g, s) values
    (1001, 'Quokkaville', 'Quokkaville'), (1002, 'quokka', 'quokka'), (1003, 'Zzyzxplanet', 'Zzyzxplanet');
  update ts_ext_pg_trgm.words set g = 'Postgres-renamed', s = 'Postgres-renamed' where id = 1;
  delete from ts_ext_pg_trgm.words where id in (2, 3);
  assert (select count(*) from ts_ext_pg_trgm.words) = 261, '260 + 3 inserted - 2 deleted = 261';

  for q in
    select * from (values
      ('inserted infix',     $q${c} like '%quokka%'$q$,       '{1002}'::bigint[]),
      ('inserted icase',     $q${c} ilike '%QUOKKA%'$q$,      '{1001,1002}'),
      ('inserted similarity',$q${c} % 'quokka'$q$,            '{1001,1002}'),
      ('inserted regex',     $q${c} ~ 'zzy.x'$q$,             '{}'),
      ('inserted regex ci',  $q${c} ~* 'zzy.x'$q$,            '{1003}'),
      ('updated value',      $q${c} like '%renamed'$q$,       '{1}'),
      ('old value gone',     $q${c} = 'Postgres'$q$,          '{}'),
      ('deleted gone',       $q${c} = 'postgresql'$q$,        '{}'),
      ('deleted siblings stay', $q${c} like 'postgresql\_%'$q$, '{26,50,74,98,122,146,170,194,218}')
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
      assert b = q.expected, format('%s on %s: expected %s, got %s', q.label, col, q.expected, b);
    end loop;
  end loop;
end $$;
rollback;

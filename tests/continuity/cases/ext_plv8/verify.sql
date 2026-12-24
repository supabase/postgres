-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available and the case's own objects are absent, report that and exit successfully
-- (conform.sh reports "n/a"). If the case schema exists, the extension was lost: fail.
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail,
       to_regnamespace('ts_ext_plv8') is not null as present \gset
\if :avail
\else
  \if :present
    do $$ begin raise exception 'continuity: ext_plv8: case objects exist but plv8 is not available on this server'; end $$;
  \endif
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 verify: read-only. The rows plv8 wrote are intact and the stored
-- JavaScript functions still compile and run (JS engine included).
begin transaction read only;
do $$
declare
  got text;
begin
  select string_agg(id || ':' || (body->>'title') || ':' || nwords, ' ' order by id) into got
    from ts_ext_plv8.docs;
  assert got = '1:alpha:4 2:beta:2 3:gamma:6', 'docs were ' || coalesce(got, 'null');

  got := ts_ext_plv8.lookup_doc(3);
  assert got = 'gamma/6', 'lookup_doc(3) via plv8.execute was ' || coalesce(got, 'null');
  assert ts_ext_plv8.lookup_doc(99) is null, 'lookup_doc(99) should be null';

  got := ts_ext_plv8.stats(array[5, 3, 9, 1])::jsonb::text;
  assert got = '{"n": 4, "max": 9, "sum": 18, "sorted": [1, 3, 5, 9]}',
    'stats() JSON was ' || coalesce(got, 'null');

  select string_agg(proname, ',' order by proname) into got
    from pg_proc p join pg_language l on l.oid = p.prolang
   where l.lanname = 'plv8' and pronamespace = 'ts_ext_plv8'::regnamespace;
  assert got = 'lookup_doc,stats,store_doc', 'plv8 functions were ' || coalesce(got, 'null');
end $$;
commit;

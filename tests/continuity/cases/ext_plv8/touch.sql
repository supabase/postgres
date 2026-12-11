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

-- ext_plv8 touch: write through plv8 again (insert, upsert), then restore the
-- three populated rows.
do $$
declare
  n int;
  got text;
begin
  n := ts_ext_plv8.store_doc(4, '{"title": "delta", "text": "one two three"}');
  assert n = 3, 'store_doc(4) should count 3 words, got ' || n;
  n := ts_ext_plv8.store_doc(2, '{"title": "beta2", "text": "jumps over again"}');
  got := ts_ext_plv8.lookup_doc(2);
  assert got = 'beta2/3', 'upsert through plv8: expected beta2/3, got ' || coalesce(got, 'null');

  delete from ts_ext_plv8.docs where id = 4;
  perform ts_ext_plv8.store_doc(2, '{"title": "beta", "text": "jumps over"}');
  assert (select count(*) from ts_ext_plv8.docs) = 3, 'expected 3 docs after restoring';
end $$;

-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail \gset
\if :avail
\else
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 populate: store three documents through the plv8 function.
select ts_ext_plv8.store_doc(1, '{"title": "alpha", "text": "the quick brown fox"}');
select ts_ext_plv8.store_doc(2, '{"title": "beta", "text": "jumps over"}');
select ts_ext_plv8.store_doc(3, '{"title": "gamma", "text": "  the lazy dog sleeps all day  "}');

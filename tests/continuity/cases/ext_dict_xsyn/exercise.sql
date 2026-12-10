-- ext_dict_xsyn exercise: dict_xsyn using the shipped sample rules file xsyn_sample.rules.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'dict_xsyn') as need \gset
\if :need
do $$
begin
  create extension if not exists dict_xsyn schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_dict_xsyn_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

-- xsyn_sample.rules: supernova sn sne 1987a
create text search dictionary x_all (template = xsyn_template, rules = 'xsyn_sample', keeporig = true, matchorig = true, matchsynonyms = false);
create text search dictionary x_syn (template = xsyn_template, rules = 'xsyn_sample', keeporig = false, matchorig = true, matchsynonyms = true);
do $$
begin
  assert ts_lexize('x_all', 'supernova') = '{supernova,sn,sne,1987a}', 'keeporig expands the original to all synonyms, got ' || ts_lexize('x_all', 'supernova');
  assert ts_lexize('x_all', 'sn') is null, 'matchsynonyms=false: a synonym alone is not matched';
  assert ts_lexize('x_syn', 'supernova') = '{sn,sne,1987a}', 'keeporig=false drops the original, got ' || ts_lexize('x_syn', 'supernova');
  assert ts_lexize('x_syn', 'sne') = '{sn,sne,1987a}', 'matchsynonyms=true: a synonym expands, got ' || ts_lexize('x_syn', 'sne');
  assert ts_lexize('x_all', 'unrelated') is null, 'unknown word not matched';
end $$;
create text search configuration tsx_xs_cfg (copy = simple);
alter text search configuration tsx_xs_cfg alter mapping for asciiword with x_all, simple;
do $$
begin
  assert to_tsvector('tsx_xs_cfg', 'supernova') @@ to_tsquery('tsx_xs_cfg', 'sne'), 'document with the original word matches a synonym query';
end $$;
rollback;

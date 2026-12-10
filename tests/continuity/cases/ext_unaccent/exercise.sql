-- ext_unaccent exercise: default unaccent dictionary and text search integration; stable under ICU and libc.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'unaccent') as need \gset
\if :need
do $$
begin
  create extension if not exists unaccent schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_unaccent_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

create table docs (id int primary key, body text);
insert into docs values (1, 'Le Café de la Gare'), (2, 'Hôtel Zürich'), (3, 'plain text');
do $$
begin
  assert unaccent('Hôtel Café Ñandú Æsir') = 'Hotel Cafe Nandu AEsir', 'unaccent strips diacritics, got ' || unaccent('Hôtel Café Ñandú Æsir');
  assert unaccent('Straße') = 'Strasse', 'unaccent expands ß, got ' || unaccent('Straße');
  assert unaccent('unaccent', 'Zürich') = 'Zurich', 'explicit dictionary argument';
  assert unaccent('already plain 123') = 'already plain 123', 'plain text unchanged';
  assert unaccent('') = '', 'empty string';
  assert ts_lexize('unaccent', 'Hôtel') = '{Hotel}', 'unaccent works as a text search dictionary';
  assert (select array_agg(id order by id) from docs where unaccent(body) ilike '%cafe%') = '{1}', 'accent-insensitive search on a table';
  assert (select array_agg(id order by id) from docs where unaccent(lower(body)) like '%zurich%') = '{2}', 'unaccent(lower()) matches';
  assert (select count(*) from docs where unaccent(body) = body) = 1, 'only the plain row is unchanged by unaccent';
end $$;
-- text search configuration chaining unaccent in front of the stemmer
create text search configuration tsx_cfg (copy = simple);
alter text search configuration tsx_cfg alter mapping for asciiword, word with unaccent, simple;
do $$
begin
  assert to_tsvector('tsx_cfg', 'Hôtel Zürich') = to_tsvector('simple', 'hotel zurich'), 'configuration with unaccent normalizes tsvector, got ' || to_tsvector('tsx_cfg', 'Hôtel Zürich');
  assert to_tsvector('tsx_cfg', 'Café') @@ to_tsquery('tsx_cfg', 'cafe'), 'accented text matches unaccented query';
end $$;
rollback;

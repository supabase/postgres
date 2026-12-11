-- ext_pgroonga setup: PGroonga in the `extensions` schema and one table with
-- four PGroonga indexes: full-text over English/Japanese text with the default
-- tokenizer (pgroonga_text_full_text_search_ops_v2), full-text over Japanese
-- with TokenMecab, exact-term (pgroonga_text_term_search_ops_v2, &=), and
-- full-text over a text[] column. PGroonga stores indexes in its own files
-- outside the heap (pgrn files), so a transition has to carry or rebuild
-- them. No rows: populate.sql adds them.
create schema if not exists extensions;
create extension if not exists pgroonga with schema extensions;

set search_path = ts_ext_pgroonga, extensions, public;

create schema ts_ext_pgroonga;

create table ts_ext_pgroonga.docs (
  id    int primary key,
  title text not null,
  body  text not null,
  ja    text not null,
  tags  text[] not null
);
create index docs_body_roonga on ts_ext_pgroonga.docs using pgroonga (body pgroonga_text_full_text_search_ops_v2);
create index docs_ja_mecab_roonga on ts_ext_pgroonga.docs using pgroonga (ja pgroonga_text_full_text_search_ops_v2)
  with (tokenizer = 'TokenMecab');
create index docs_title_roonga on ts_ext_pgroonga.docs using pgroonga (title pgroonga_text_term_search_ops_v2);
create index docs_tags_roonga on ts_ext_pgroonga.docs using pgroonga (tags pgroonga_text_array_full_text_search_ops_v2);

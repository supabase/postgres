-- core_text_indexes setup: a table of deliberately locale-sensitive words and
-- the index kinds whose on-disk order depends on collation (glibc/ICU changes
-- across upgrades are the classic corruption source). No rows (populate.sql
-- adds them). No extensions needed.
--
-- Indexes: default-collation btree, COLLATE "C" btree, text_pattern_ops btree
-- (LIKE 'prefix%'), a unique expression index on lower(word), and a
-- multicolumn index. When the ICU collation "und-x-icu" or the libc collation
-- "en_US.utf8" is present in pg_collation, an index under it is added too;
-- verify.sql checks whichever of those indexes exist.
create schema ts_core_text_indexes;

create table ts_core_text_indexes.words (
  id   int primary key,
  word text not null,
  tag  int not null default 0,   -- 0 for the first spelling of a word, k for its k-th case/accent variant
  grp  int not null
);

create index words_word_idx on ts_core_text_indexes.words (word);
create index words_c_idx on ts_core_text_indexes.words (word collate "C");
create index words_pat_idx on ts_core_text_indexes.words (word text_pattern_ops);
create unique index words_lower_key on ts_core_text_indexes.words (lower(word), tag);
create index words_grp_word_idx on ts_core_text_indexes.words (grp, word);

do $$
begin
  if exists (select 1 from pg_collation where collname = 'und-x-icu') then
    create index words_word_icu_idx on ts_core_text_indexes.words (word collate "und-x-icu");
  end if;
  if exists (select 1 from pg_collation where collname = 'en_US.utf8') then
    begin
      create index words_word_libc_idx on ts_core_text_indexes.words (word collate "en_US.utf8");
    exception when others then
      null;   -- listed in pg_collation but not usable by this OS: no index, no checks
    end;
  end if;
end $$;

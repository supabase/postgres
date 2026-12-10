-- ext_isn setup: isn in `extensions`; a books table with isbn13 columns under
-- btree and hash indexes, and an issn column. No rows.
create schema if not exists extensions;
create extension if not exists isn with schema extensions;

create schema ts_ext_isn;
set search_path = ts_ext_isn, extensions, public;

create table ts_ext_isn.books (
  id     int primary key,
  isbn   isbn13 not null unique,
  isbn_h isbn13 not null,
  serial issn
);
create index books_isbn_h_hash on ts_ext_isn.books using hash (isbn_h);

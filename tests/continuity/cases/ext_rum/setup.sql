-- ext_rum setup: rum in the `extensions` schema and one table carrying four
-- RUM indexes: rum_tsvector_ops (positional ranking), rum_tsvector_hash_ops,
-- rum_tsvector_addon_ops (ordering by an attached timestamp), and
-- rum_int4_ops (ordering by integer distance). Each tsvector index has its own
-- column holding the same document so each is checked on its own. No rows.
create schema if not exists extensions;
create extension if not exists rum with schema extensions;

set search_path = ts_ext_rum, extensions, public;

create schema ts_ext_rum;

create table ts_ext_rum.docs (
  id   int primary key,
  body text not null,
  t1   tsvector not null,   -- rum_tsvector_ops
  t2   tsvector not null,   -- rum_tsvector_hash_ops
  t3   tsvector not null,   -- rum_tsvector_addon_ops, attached to d
  d    timestamp not null,
  n    int not null
);
create index docs_t1_rum on ts_ext_rum.docs using rum (t1 rum_tsvector_ops);
create index docs_t2_rum on ts_ext_rum.docs using rum (t2 rum_tsvector_hash_ops);
create index docs_t3_rum on ts_ext_rum.docs using rum (t3 rum_tsvector_addon_ops, d)
  with (attach = 'd', to = 't3');
create index docs_n_rum on ts_ext_rum.docs using rum (n rum_int4_ops);

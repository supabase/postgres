-- ext_vector setup: pgvector in the `extensions` schema (Supabase convention;
-- the extension version is chosen by the driver) and one table with both an
-- hnsw index (cosine) and an ivfflat index (L2). No rows: populate.sql adds
-- them. Later files set search_path so they work wherever the extension lives.
create schema if not exists extensions;
create extension if not exists vector with schema extensions;

set search_path = ts_ext_vector, extensions, public;

create schema ts_ext_vector;

create table ts_ext_vector.items (
  id        int primary key,
  tag       text not null,
  embedding vector(3) not null
);
create index items_hnsw_cosine_idx on ts_ext_vector.items
  using hnsw (embedding vector_cosine_ops);
create index items_ivfflat_l2_idx on ts_ext_vector.items
  using ivfflat (embedding vector_l2_ops) with (lists = 10);

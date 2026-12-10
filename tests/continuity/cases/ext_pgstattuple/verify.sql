-- ext_pgstattuple verify: read-only. Live tuple count is exactly 500 and the
-- structural numbers are sane; the pkey index is a version-4 btree. Dead
-- tuple counts are deliberately not asserted (vacuum timing).
begin transaction read only;
set local search_path = public, extensions;
do $$
declare
  r record;
  i record;
begin
  select * into r from pgstattuple('ts_ext_pgstattuple.items'::regclass);
  assert r.tuple_count = 500, 'pgstattuple tuple_count expected 500, got ' || r.tuple_count;
  assert r.table_len > 0 and r.table_len % 8192 = 0, 'table_len is a positive multiple of the block size, got ' || r.table_len;
  assert r.tuple_len > 0 and r.tuple_len <= r.table_len, 'tuple_len within table_len, got ' || r.tuple_len;
  assert r.tuple_percent between 0 and 100 and r.free_percent between 0 and 100, 'percentages in range';

  select * into i from pgstatindex('ts_ext_pgstattuple.items_pkey'::regclass);
  assert i.version = 4, 'btree metapage version expected 4, got ' || i.version;
  assert i.leaf_pages >= 1, 'pkey has at least one leaf page, got ' || i.leaf_pages;
  assert i.avg_leaf_density between 1 and 100, 'avg_leaf_density in range, got ' || i.avg_leaf_density;
end $$;
commit;

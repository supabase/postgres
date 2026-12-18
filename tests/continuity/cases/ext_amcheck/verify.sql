-- ext_amcheck verify: read-only. Every btree index on the table passes
-- bt_index_check with heapallindexed (so an index that no longer agrees with
-- its heap, e.g. after a collation/ordering change, fails here) and the heap
-- itself has no corruption. Both work on a hot standby.
begin transaction read only;
do $$
declare
  r record;
  n int := 0;
begin
  assert (select count(*) from ts_ext_amcheck.items) = 2000, 'items has 2000 rows';
  for r in select i.indexrelid::regclass as idx
             from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam
            where i.indrelid = 'ts_ext_amcheck.items'::regclass and a.amname = 'btree'
            order by 1::text
  loop
    perform bt_index_check(r.idx, true);
    n := n + 1;
  end loop;
  assert n = 4, 'four btree indexes were checked, got ' || n;
  assert (select count(*) from verify_heapam('ts_ext_amcheck.items')) = 0,
    'verify_heapam reports no corruption on items';
  -- index-only scans over the checked indexes still answer
  assert (select count(*) from ts_ext_amcheck.items where tag like 'tag3-%') = 200, 'tag3 rows';
end $$;
commit;

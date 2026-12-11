-- ext_amcheck touch: rewrite every row (new tuple versions in all four
-- indexes), add and remove some rows, then check again with the stronger
-- parent check. The net row set is unchanged, so verify.sql still holds.
update ts_ext_amcheck.items set name = name;
insert into ts_ext_amcheck.items select i, md5(i::text), 'extra' from generate_series(3001, 3100) as s (i);
delete from ts_ext_amcheck.items where id > 3000;

do $$
declare
  r record;
begin
  for r in select i.indexrelid::regclass as idx
             from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam
            where i.indrelid = 'ts_ext_amcheck.items'::regclass and a.amname = 'btree'
  loop
    perform bt_index_check(r.idx, true);
    perform bt_index_parent_check(r.idx, true, true);
  end loop;
  assert (select count(*) from verify_heapam('ts_ext_amcheck.items')) = 0, 'no heap corruption after writes';
  assert (select count(*) from ts_ext_amcheck.items) = 2000, 'items back to 2000 rows';
end $$;

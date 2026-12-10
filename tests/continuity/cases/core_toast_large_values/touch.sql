-- core_toast_large_values touch: update, delete and insert toasted rows;
-- checks by md5/length; rolled back so verify.sql holds.
begin;
do $$
declare
  has_lz4 boolean := exists (select 1 from information_schema.columns
                              where table_schema = 'ts_core_toast_large_values' and table_name = 'docs' and column_name = 'c_lz4');
begin
  -- rewrite a toasted value; an unrelated-column update must keep the old toast value intact
  update ts_core_toast_large_values.docs set t = repeat('0123456789', 50000) where id = 1;
  assert (select (length(t), md5(t)) from ts_core_toast_large_values.docs where id = 1) = (500000, md5(repeat('0123456789', 50000))), 'replaced t of row 1';
  update ts_core_toast_large_values.docs set pl = 'changed' where id = 2;
  assert (select md5(t) from ts_core_toast_large_values.docs where id = 2) = 'f86e54348abbf3021a0afd06685574d6', 'update of another column leaves toasted t of row 2 intact';
  assert (select md5(b) from ts_core_toast_large_values.docs where id = 2) = '5d43e30a41c5ae0dc28159eb8a88f5f9', 'and the toasted bytea';
  -- concatenation/substring over toasted values
  update ts_core_toast_large_values.docs set t = t || 'END' where id = 5;
  assert (select (length(t), right(t, 4)) from ts_core_toast_large_values.docs where id = 5) = (120003, '😀END'::text), 'append to multibyte toasted text';
  assert (select substr(t, 119999, 3) from ts_core_toast_large_values.docs where id = 5) = '本😀E', 'substr across the append boundary';
  assert (select substring(b from 3 for 4) from ts_core_toast_large_values.docs where id = 1) = '\xbeefdead', 'bytea substring of toasted value';
  assert (select position('\x0102'::bytea in b) from ts_core_toast_large_values.docs where id = 3) = 0, 'position in empty bytea';
  -- new rows
  insert into ts_core_toast_large_values.docs (id, t, b, j, ext, c_pglz)
  values (6, repeat('new', 100000), decode(repeat('00ff', 200000), 'hex'), jsonb_build_object('arr', (select jsonb_agg(i) from generate_series(1, 30000) i)),
          repeat('new', 100000), repeat('pg', 100000));
  assert (select (length(t), md5(t)) from ts_core_toast_large_values.docs where id = 6) = (300000, md5(repeat('new', 100000))), 'new row t';
  assert (select jsonb_array_length(j -> 'arr') from ts_core_toast_large_values.docs where id = 6) = 30000, 'new row jsonb';
  assert (select pg_column_compression(ext) from ts_core_toast_large_values.docs where id = 6) is null, 'new external value is not compressed';
  assert (select pg_column_compression(c_pglz) from ts_core_toast_large_values.docs where id = 6) = 'pglz', 'new pglz column value is pglz';
  if has_lz4 then
    update ts_core_toast_large_values.docs set c_lz4 = repeat('lz4', 100000) where id = 6;
    assert (select pg_column_compression(c_lz4) from ts_core_toast_large_values.docs where id = 6) = 'lz4', 'new lz4 column value is lz4';
  end if;
  -- plain storage refuses a value that cannot fit in a row
  begin
    update ts_core_toast_large_values.docs set pl = repeat('p', 20000) where id = 1;
    assert false, 'a 20 kB value in a plain column must not fit in a page';
  exception when program_limit_exceeded then null;
  end;
  -- a copy of toasted values into another row, then delete the original
  insert into ts_core_toast_large_values.docs (id, t, b) select 7, t, b from ts_core_toast_large_values.docs where id = 2;
  delete from ts_core_toast_large_values.docs where id = 2;
  assert (select md5(t) from ts_core_toast_large_values.docs where id = 7) = 'f86e54348abbf3021a0afd06685574d6', 'copy survives deletion of the original';
  assert (select count(*) from ts_core_toast_large_values.docs where id = 2) = 0, 'row 2 deleted';
end $$;
rollback;

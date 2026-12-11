-- core_toast_large_values populate: deterministic large values.
--   1  highly compressible: 200 kB text, 400 kB bytea, ~150 kB jsonb
--   2  poorly compressible: 2 MB of md5 hex text, 1 MB bytea (decode of it), jsonb of md5 strings
--   3  small values (stay in-line), including an empty string and empty bytea
--   4  NULLs
--   5  multibyte text (3-4 byte UTF-8) near 400 kB
insert into ts_core_toast_large_values.docs (id, t, b, j, ext, mn, pl, c_pglz) values
  (1, repeat('abcdefghij', 20000),
      decode(repeat('deadbeef', 100000), 'hex'),
      jsonb_build_object('k', repeat('x', 150000), 'n', 1),
      repeat('abcdefghij', 20000),
      repeat('m', 6000),
      'plain small',
      repeat('pglz', 50000)),
  (2, (select string_agg(md5(i::text), '') from generate_series(1, 60000) i),
      decode((select string_agg(md5(i::text), '') from generate_series(1, 32000) i), 'hex'),
      (select jsonb_build_object('md5s', jsonb_agg(md5(i::text) order by i)) from generate_series(1, 2000) i),
      (select string_agg(md5(i::text), '') from generate_series(1, 60000) i),
      (select string_agg(md5(i::text), '') from generate_series(1, 100) i),
      'plain two',
      (select string_agg(md5(i::text), '') from generate_series(1, 4000) i)),
  (3, 'small', '\x0102'::bytea, '{"a": 1}', '', '', '', ''),
  (4, null, null, null, null, null, null, null),
  (5, repeat('é日本😀', 30000), null, null, repeat('é日本😀', 30000), null, null, null);
update ts_core_toast_large_values.docs set b = ''::bytea where id = 3;

do $$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'ts_core_toast_large_values' and table_name = 'docs' and column_name = 'c_lz4') then
    update ts_core_toast_large_values.docs set c_lz4 = repeat('lz4!', 50000) where id = 1;
    update ts_core_toast_large_values.docs set c_lz4 = (select string_agg(md5(i::text), '') from generate_series(1, 4000) i) where id = 2;
  end if;
end $$;

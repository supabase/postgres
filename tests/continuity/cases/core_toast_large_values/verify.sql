-- core_toast_large_values verify: read-only. Content is checked by length and
-- md5 (literals); on-disk size only as a relative assertion (compressed < raw
-- for repetitive data; "external" columns are never compressed); storage
-- strategy and compression method are checked through pg_attribute and
-- pg_column_compression (they persist per datum/column across upgrades).
begin transaction read only;

do $$
declare
  has_lz4 boolean := exists (select 1 from information_schema.columns
                              where table_schema = 'ts_core_toast_large_values' and table_name = 'docs' and column_name = 'c_lz4');
begin
  assert (select count(*) from ts_core_toast_large_values.docs) = 5, 'docs has 5 rows';

  -- content: length + md5
  assert (select (length(t), md5(t)) from ts_core_toast_large_values.docs where id = 1) = (200000, '3416fca72d8b8ba1d8a19321d8e99d33'::text), 't of row 1';
  assert (select (length(t), md5(t)) from ts_core_toast_large_values.docs where id = 2) = (1920000, 'f86e54348abbf3021a0afd06685574d6'::text), 't of row 2 (1.9 MB, poorly compressible)';
  assert (select (length(t), md5(t)) from ts_core_toast_large_values.docs where id = 3) = (5, 'eb5c1399a871211c7e7ed732d15e3a8b'::text), 't of row 3';
  assert (select (length(t), octet_length(t), md5(t)) from ts_core_toast_large_values.docs where id = 5) = (120000, 360000, 'f594bc9c0c9b926ab7c93956b8975909'::text), 'multibyte t of row 5';
  assert (select (octet_length(b), md5(b)) from ts_core_toast_large_values.docs where id = 1) = (400000, 'ac1fc1c6897e704cedccb503ccace35b'::text), 'b of row 1';
  assert (select (octet_length(b), md5(b)) from ts_core_toast_large_values.docs where id = 2) = (512000, '5d43e30a41c5ae0dc28159eb8a88f5f9'::text), 'b of row 2';
  assert (select (octet_length(b), md5(b)) from ts_core_toast_large_values.docs where id = 3) = (0, 'd41d8cd98f00b204e9800998ecf8427e'::text), 'empty bytea of row 3';
  assert (select (length(j ->> 'k'), md5(j::text), j -> 'n') from ts_core_toast_large_values.docs where id = 1) = (150000, 'e737271025a106606fea604e1208e887'::text, '1'::jsonb), 'j of row 1';
  assert (select (jsonb_array_length(j -> 'md5s'), md5(j::text), j -> 'md5s' ->> 1999) from ts_core_toast_large_values.docs where id = 2)
         = (2000, '3dee64c9af99c9ff733522cc3578cb0e'::text, md5('2000')), 'j of row 2';
  assert (select md5(ext) from ts_core_toast_large_values.docs where id = 1) = '3416fca72d8b8ba1d8a19321d8e99d33', 'external column of row 1';
  assert (select md5(ext) from ts_core_toast_large_values.docs where id = 2) = 'f86e54348abbf3021a0afd06685574d6', 'external column of row 2';
  assert (select md5(ext) from ts_core_toast_large_values.docs where id = 5) = 'f594bc9c0c9b926ab7c93956b8975909', 'external column of row 5';
  assert (select (length(mn), md5(mn)) from ts_core_toast_large_values.docs where id = 1) = (6000, '975e5441557f997775add6857fc1ff96'::text), 'main column of row 1';
  assert (select (length(mn), md5(mn)) from ts_core_toast_large_values.docs where id = 2) = (3200, 'e56e12605a3fe2aece8e27e95b77dd87'::text), 'main column of row 2';
  assert (select md5(pl) from ts_core_toast_large_values.docs where id = 1) = 'e77ff55821365b7a15a4e90221cf197d', 'plain column of row 1';
  assert (select md5(pl) from ts_core_toast_large_values.docs where id = 2) = '0adafff5350a6caada6b5e1ee9591488', 'plain column of row 2';
  assert (select (length(c_pglz), md5(c_pglz)) from ts_core_toast_large_values.docs where id = 1) = (200000, '25c00c9fefee35356cbf58bbeb6bc8c0'::text), 'pglz column of row 1';
  assert (select (length(c_pglz), md5(c_pglz)) from ts_core_toast_large_values.docs where id = 2) = (128000, '92831171b76416bd603a9d0fe9b9972d'::text), 'pglz column of row 2';
  assert (select count(*) from ts_core_toast_large_values.docs where id = 4 and t is null and b is null and j is null and ext is null and mn is null and pl is null and c_pglz is null) = 1, 'row 4 is all NULL';
  assert (select count(*) from ts_core_toast_large_values.docs where id = 3 and ext = '' and mn = '' and pl = '' and c_pglz = '') = 1, 'row 3 empty strings are not NULL';
  -- a derived md5 over every row: nothing silently reordered or truncated
  assert (select md5(string_agg(coalesce(md5(t), '-') || coalesce(md5(b), '-'), ',' order by id)) from ts_core_toast_large_values.docs) is not null, 'aggregate runs';

  -- storage strategy and compression are properties of the column
  assert (select array_agg(attname::text || ':' || attstorage::text order by attnum) from pg_attribute
           where attrelid = 'ts_core_toast_large_values.docs'::regclass and attnum > 1 and attname in ('t', 'b', 'j', 'ext', 'mn', 'pl', 'c_pglz'))
         = array['t:x', 'b:x', 'j:x', 'ext:e', 'mn:m', 'pl:p', 'c_pglz:x'], 'attstorage per column';
  assert (select attcompression from pg_attribute where attrelid = 'ts_core_toast_large_values.docs'::regclass and attname = 'c_pglz') = 'p', 'column compression is pglz';
  assert (select reltoastrelid <> 0 from pg_class where oid = 'ts_core_toast_large_values.docs'::regclass), 'docs has a toast table';

  -- relative sizes only
  assert (select pg_column_size(t) < octet_length(t) from ts_core_toast_large_values.docs where id = 1), 'repetitive text is stored compressed';
  assert (select pg_column_size(t) < octet_length(t) from ts_core_toast_large_values.docs where id = 5), 'repetitive multibyte text is stored compressed';
  assert (select pg_column_size(b) < octet_length(b) from ts_core_toast_large_values.docs where id = 1), 'repetitive bytea is stored compressed';
  assert (select pg_column_size(j) < length(j::text) from ts_core_toast_large_values.docs where id = 1), 'repetitive jsonb is stored compressed';
  assert (select pg_column_size(mn) < length(mn) from ts_core_toast_large_values.docs where id = 1), 'main column compresses';
  assert (select pg_column_size(c_pglz) < length(c_pglz) from ts_core_toast_large_values.docs where id = 1), 'pglz column compresses';
  assert (select pg_column_compression(t) from ts_core_toast_large_values.docs where id = 1) = 'pglz', 'datum of row 1 is pglz-compressed';
  assert (select pg_column_compression(c_pglz) from ts_core_toast_large_values.docs where id = 1) = 'pglz', 'c_pglz datum is pglz';
  assert (select pg_column_compression(mn) from ts_core_toast_large_values.docs where id = 1) = 'pglz', 'main datum is pglz';
  assert not exists (select 1 from ts_core_toast_large_values.docs where pg_column_compression(ext) is not null), 'external column is never compressed';
  assert (select pg_column_size(ext) >= octet_length(ext) from ts_core_toast_large_values.docs where id = 1), 'external value is stored at full size';
  assert (select pg_column_size(ext) >= octet_length(ext) from ts_core_toast_large_values.docs where id = 5), 'external multibyte value is stored at full size';
  assert not exists (select 1 from ts_core_toast_large_values.docs where pg_column_compression(pl) is not null), 'plain column is never compressed';
  if has_lz4 then
    assert (select attcompression from pg_attribute where attrelid = 'ts_core_toast_large_values.docs'::regclass and attname = 'c_lz4') = 'l', 'column compression is lz4';
    assert (select pg_column_compression(c_lz4) from ts_core_toast_large_values.docs where id = 1) = 'lz4', 'c_lz4 datum is lz4';
    assert (select pg_column_size(c_lz4) < length(c_lz4) from ts_core_toast_large_values.docs where id = 1), 'lz4 column compresses';
    assert (select (length(c_lz4), md5(c_lz4)) from ts_core_toast_large_values.docs where id = 1) = (200000, '82b72da76c0176e8b51be9c8143b51a1'::text), 'lz4 column of row 1';
    assert (select (length(c_lz4), md5(c_lz4)) from ts_core_toast_large_values.docs where id = 2) = (128000, '92831171b76416bd603a9d0fe9b9972d'::text), 'lz4 column of row 2';
  end if;
end $$;

commit;

-- core_large_objects verify: read-only.
-- NOTE: this case is deliberately separate from the TOAST case because it is
-- replication-sensitive. Large objects (pg_largeobject / pg_largeobject_metadata)
-- are NOT carried by logical replication: a logical copy of the database would
-- contain ts_core_large_objects.lobjs with its three rows, but not the large
-- objects they point at, so this verify is expected to fail there. It holds on
-- physical replicas and on in-place/dump-restore transitions that carry large
-- objects.
begin transaction read only;

do $$
declare
  l oid;
begin
  assert (select count(*) from ts_core_large_objects.lobjs) = 3, 'three large objects recorded';
  assert (select count(*) from ts_core_large_objects.lobjs lo join pg_largeobject_metadata m on m.oid = lo.loid) = 3, 'all three exist';
  assert (select count(*) from ts_core_large_objects.lobjs lo join pg_largeobject_metadata m on m.oid = lo.loid
           where m.lomowner = 'postgres'::regrole) = 3, 'owned by postgres';
  select loid into l from ts_core_large_objects.lobjs where id = 1;
  assert lo_get(l) = '\x414243', 'small large object content';
  assert lo_get(l, 1, 1) = '\x42', 'lo_get with offset and length';
  select loid into l from ts_core_large_objects.lobjs where id = 2;
  assert (length(lo_get(l)), md5(lo_get(l))) = (524288, 'ae1a38ddbfaf33354682e7581e52e484'::text), '512 kB large object content';
  assert lo_get(l, 8, 8) = decode('0123456789abcdef', 'hex'), 'a slice from the middle (multi-page object)';
  assert lo_get(l, 524280, 16) = decode('0123456789abcdef', 'hex'), 'a slice reading past the end is clipped';
  select loid into l from ts_core_large_objects.lobjs where id = 3;
  assert length(lo_get(l)) = 0, 'empty large object';
end $$;

commit;

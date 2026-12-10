-- core_large_objects exercise: self-contained. Large object API round trip
-- (create, slice, seek/write/read, truncate, unlink). Private large objects,
-- rolled back.
begin;
do $$
declare
  l oid;
  fd int;
begin
  l := lo_from_bytea(0, decode((select string_agg(md5(i::text), '') from generate_series(1, 4000) i), 'hex'));
  assert length(lo_get(l)) = 64000 and md5(lo_get(l)) = md5(decode((select string_agg(md5(i::text), '') from generate_series(1, 4000) i), 'hex')), 'lo_from_bytea round trip';
  assert lo_get(l, 16, 16) = decode(md5('2'), 'hex'), 'slice of a large object';
  fd := lo_open(l, 131072 | 262144);
  assert lo_lseek(fd, 0, 2) = 64000, 'lo_lseek to end reports the size';
  assert lowrite(fd, '\x01020304') = 4, 'lowrite';
  assert lo_tell(fd) = 64004, 'lo_tell after write';
  assert lo_lseek(fd, 64000, 0) = 64000, 'lo_lseek back';
  assert loread(fd, 8) = '\x01020304', 'loread sees what was written, clipped at the end';
  perform lo_truncate(fd, 10);
  perform lo_close(fd);
  assert length(lo_get(l)) = 10, 'lo_truncate';
  assert (select lomowner = 'postgres'::regrole from pg_largeobject_metadata where oid = l), 'owner is the creating role';
  assert lo_unlink(l) = 1, 'lo_unlink';
  begin
    perform lo_get(l);
    assert false, 'reading an unlinked large object must fail';
  exception when undefined_object then null;
  end;
  assert lo_creat(-1) <> 0, 'lo_creat';
  l := lo_create(0);
  assert (select count(*) from pg_largeobject_metadata where oid = l) = 1, 'lo_create makes a metadata row';
end $$;
rollback;

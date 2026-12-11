-- core_large_objects touch: write the large objects populate created (lo_put,
-- lo_truncate, lo_unlink) and create a new one; checks by content; rolled back
-- so verify.sql holds.
begin;
do $$
declare
  l oid;
  fd int;
begin
  select loid into l from ts_core_large_objects.lobjs where id = 1;
  perform lo_put(l, 3, '\x44');
  assert lo_get(l) = '\x41424344', 'lo_put appends at the end';
  perform lo_put(l, 1, '\x7a');
  assert lo_get(l) = '\x417a4344', 'lo_put overwrites in the middle';
  fd := lo_open(l, 131072 | 262144);
  perform lo_truncate(fd, 2);
  perform lo_close(fd);
  assert lo_get(l) = '\x417a', 'lo_truncate shortens';
  select loid into l from ts_core_large_objects.lobjs where id = 2;
  perform lo_put(l, 524288, '\xff');
  assert (select length(lo_get(l))) = 524289, 'large object grows by one byte';
  assert lo_get(l, 524287, 2) = '\xefff', 'last bytes';
  select loid into l from ts_core_large_objects.lobjs where id = 3;
  perform lo_put(l, 0, '\x01');
  assert lo_get(l) = '\x01', 'empty large object accepts a write';
  perform lo_unlink(l);
  assert not exists (select 1 from pg_largeobject_metadata where oid = l), 'lo_unlink removes it';
  l := lo_from_bytea(0, decode(repeat('ab', 300000), 'hex'));
  assert (select md5(lo_get(l))) = md5(decode(repeat('ab', 300000), 'hex')), 'new 300 kB large object round-trips';
  perform lo_unlink(l);
end $$;
rollback;

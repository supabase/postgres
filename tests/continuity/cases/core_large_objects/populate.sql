-- core_large_objects populate: three large objects owned by postgres, recorded
-- in lobjs: 1 small (3 bytes), 2 multi-page (512 kB), 3 empty.
insert into ts_core_large_objects.lobjs (id, loid) values
  (1, lo_from_bytea(0, '\x414243')),
  (2, lo_from_bytea(0, decode(repeat('0123456789abcdef', 65536), 'hex'))),
  (3, lo_create(0));

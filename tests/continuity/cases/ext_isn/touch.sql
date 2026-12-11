-- ext_isn touch: writes through the table and its indexes, then rolls back.
begin;
set local search_path = ts_ext_isn, extensions, public;
set local enable_seqscan = off;
do $$
begin
  begin
    insert into ts_ext_isn.books (id, isbn, isbn_h) values (100, '978-0-306-40615-7', '978-0-306-40615-7');
    assert false, 'unique btree on isbn13 must reject a duplicate';
  exception when unique_violation then null;
  end;
  insert into ts_ext_isn.books (id, isbn, isbn_h) values (101, '0-8044-2957-X', '0-8044-2957-X');
  assert (select id from ts_ext_isn.books where isbn = '978-0-8044-2957-3') = 101, 'ISBN-10 input stored as ISBN-13, found by btree';
  assert (select id from ts_ext_isn.books where isbn_h = '9780804429573') = 101, 'found by hash index';
  update ts_ext_isn.books set isbn_h = '978-1-4028-9462-6' where id = 101;
  assert (select array_agg(id order by id) from ts_ext_isn.books where isbn_h = '978-1-4028-9462-6') = '{3,101}', 'hash index sees updated value';
  delete from ts_ext_isn.books where id = 101;
  assert (select count(*) from ts_ext_isn.books) = 5, 'back to 5 rows';
end $$;
rollback;

-- ext_isn verify: read-only; normalized output, conversions, validity, and
-- btree/hash index lookups agree with a seq scan.
begin transaction read only;
set local search_path = ts_ext_isn, extensions, public;

do $$
declare
  col text;
  val text;
  got int[];
  want int[];
begin
  assert (select count(*) from ts_ext_isn.books) = 5, 'books has 5 rows';
  assert (select isbn::text from ts_ext_isn.books where id = 3) = '978-1-4028-9462-6', 'ISBN-13 hyphenation normalized';
  assert (select isbn::isbn::text from ts_ext_isn.books where id = 1) = '0-306-40615-2', 'isbn13 -> isbn (10-digit) conversion';
  assert (select isbn::ean13::text from ts_ext_isn.books where id = 1) = '978-0-306-40615-7', 'isbn13 -> ean13';
  assert (select serial::text from ts_ext_isn.books where id = 1) = '0378-5955', 'issn text';
  assert (select serial::text from ts_ext_isn.books where id = 3) = '0000-0019', 'issn text, id 3';
  assert (select isbn::text from ts_ext_isn.books where isbn = '0-306-40615-2'::isbn::isbn13) = '978-0-306-40615-7', 'lookup via 10-digit ISBN converted';
  assert (select is_valid(isbn) from ts_ext_isn.books where id = 2), 'is_valid on stored ISBN';
  assert (select count(*) from ts_ext_isn.books where isbn > '978-0-306-40615-7') = 3, 'ordering: 3 ISBNs above 978-0-306-40615-7';
  assert make_valid('978-0-306-40615-8!'::isbn13)::text = '978-0-306-40615-7', 'make_valid repairs check digit';
  assert not is_valid('978-0-306-40615-8!'::isbn13), 'weak-mode invalid ISBN is flagged';
  assert (isbn13 '978-0-596-52068-7')::isbn::text = '0-596-52068-9', 'isbn13 -> isbn, second book';
  assert '012345678905'::upc::text = '012345678905', 'upc text';
  begin
    perform '978-0-306-40615-8'::isbn13;
    assert false, 'bad ISBN check digit must be rejected';
  exception when others then
    assert sqlerrm like 'invalid check digit for ISBN number%', 'check-digit error text: ' || sqlerrm;
  end;

  foreach col in array array['isbn', 'isbn_h'] loop
    foreach val in array array['978-0-596-52068-7', '9780131103627', '978-9-99-999999-1'] loop
      set local enable_seqscan = off; set local enable_indexscan = on; set local enable_bitmapscan = on;
      execute format('select array_agg(id order by id) from ts_ext_isn.books where %I = %L::isbn13', col, val) into got;
      set local enable_seqscan = on; set local enable_indexscan = off; set local enable_bitmapscan = off;
      execute format('select array_agg(id order by id) from ts_ext_isn.books where %I = %L::isbn13', col, val) into want;
      assert got is not distinct from want, format('%s = %s: index %s vs seq scan %s', col, val, got, want);
      assert want is not distinct from (case val when '978-0-596-52068-7' then '{4}'::int[] when '9780131103627' then '{5}'::int[] end),
        format('%s = %s: rows %s', col, val, want);
    end loop;
  end loop;
end $$;

commit;

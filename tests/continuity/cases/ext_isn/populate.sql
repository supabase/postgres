-- ext_isn populate: five valid ISBN-13s (both columns hold the same value), three ISSNs.
set search_path = ts_ext_isn, extensions, public;

insert into ts_ext_isn.books (id, isbn, isbn_h, serial) values
  (1, '978-0-306-40615-7', '978-0-306-40615-7', '0378-5955'),
  (2, '978-3-16-148410-0', '978-3-16-148410-0', null),
  (3, '9781402894626',     '9781402894626',     '0000-0019'),
  (4, '978-0-596-52068-7', '978-0-596-52068-7', null),
  (5, '978-0-13-110362-7', '978-0-13-110362-7', null);

-- ext_citext populate: six rows; mixed case preserved on storage. Names of
-- rows 1-5 are ASCII letters only, so their order is the same under ICU and libc.
set search_path = ts_ext_citext, extensions, public;

insert into ts_ext_citext.users (id, email, name) values
  (1, 'Alice@Example.com', 'alice'),
  (2, 'bob@example.com',   'Bob'),
  (3, 'CAROL@example.com', 'carol'),
  (4, 'dave@Example.COM',  'DAVE'),
  (5, 'Eve@example.com',   'eve'),
  (6, 'frank@example.com', 'Émile');

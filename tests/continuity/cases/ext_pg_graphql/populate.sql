-- ext_pg_graphql populate: two authors, five books.
insert into ts_ext_pg_graphql.author (id, name) values (1, 'Ada'), (2, 'Brian');
insert into ts_ext_pg_graphql.book (id, author_id, title, pages) values
  (1, 1, 'Analytical Engines', 120),
  (2, 1, 'Notes on Notes', 80),
  (3, 2, 'The C Book', 272),
  (4, 2, 'Unix Tales', null),
  (5, 1, 'Bernoulli Numbers', 45);

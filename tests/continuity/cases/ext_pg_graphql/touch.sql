-- ext_pg_graphql touch: mutations through the GraphQL layer on the populated
-- tables, and DDL on them (pg_graphql's event triggers must refresh the
-- schema), all rolled back so verify.sql still passes.
begin;
set local search_path = ts_ext_pg_graphql;
do $$
declare
  r jsonb;
begin
  -- insert
  r := graphql.resolve($q$ mutation { insertIntoBookCollection(objects: [{id: 100, authorId: 2, title: "New Book", pages: 10}]) { affectedCount records { id title } } } $q$);
  assert r = '{"data": {"insertIntoBookCollection": {"affectedCount": 1, "records": [{"id": 100, "title": "New Book"}]}}}'::jsonb,
    'insert mutation result: ' || r::text;
  assert (select count(*) from ts_ext_pg_graphql.book) = 6, 'row inserted through GraphQL';

  -- update
  r := graphql.resolve($q$ mutation { updateBookCollection(set: {pages: 11}, filter: {id: {eq: 100}}) { affectedCount records { pages } } } $q$);
  assert r = '{"data": {"updateBookCollection": {"affectedCount": 1, "records": [{"pages": 11}]}}}'::jsonb, 'update mutation result: ' || r::text;
  assert (select pages from ts_ext_pg_graphql.book where id = 100) = 11, 'row updated through GraphQL';

  -- delete
  r := graphql.resolve($q$ mutation { deleteFromBookCollection(filter: {id: {eq: 100}}) { affectedCount } } $q$);
  assert r = '{"data": {"deleteFromBookCollection": {"affectedCount": 1}}}'::jsonb, 'delete mutation result: ' || r::text;
  assert (select count(*) from ts_ext_pg_graphql.book) = 5, 'row deleted through GraphQL';

  -- a constraint violation surfaces as a GraphQL error and writes nothing
  r := graphql.resolve($q$ mutation { insertIntoBookCollection(objects: [{id: 101, authorId: 99, title: "Orphan"}]) { affectedCount } } $q$);
  assert r -> 'errors' is not null, 'foreign key violation is reported as an error: ' || r::text;
  assert (select count(*) from ts_ext_pg_graphql.book) = 5, 'no row written by the failed mutation';

  -- DDL is picked up by the schema: add a column ...
  alter table ts_ext_pg_graphql.book add column isbn text;
  r := graphql.resolve($q$ query { __type(name: "Book") { fields { name } } } $q$);
  assert exists (select 1 from jsonb_array_elements(r #> '{data,__type,fields}') f where f ->> 'name' = 'isbn'),
    'new column appears in the Book type: ' || r::text;
  r := graphql.resolve($q$ mutation { insertIntoBookCollection(objects: [{id: 102, authorId: 1, title: "With ISBN", isbn: "978-0"}]) { records { isbn } } } $q$);
  assert r = '{"data": {"insertIntoBookCollection": {"records": [{"isbn": "978-0"}]}}}'::jsonb, 'new column is writable through GraphQL: ' || r::text;

  -- ... and drop it again (the reverse DDL)
  alter table ts_ext_pg_graphql.book drop column isbn;
  r := graphql.resolve($q$ query { __type(name: "Book") { fields { name } } } $q$);
  assert not exists (select 1 from jsonb_array_elements(r #> '{data,__type,fields}') f where f ->> 'name' = 'isbn'),
    'dropped column disappears from the Book type: ' || r::text;
  r := graphql.resolve($q$ query { bookCollection { edges { node { isbn } } } } $q$);
  assert r -> 'errors' is not null, 'querying the dropped column is an error: ' || r::text;

  -- a new table becomes a new collection; dropping it removes it
  create table ts_ext_pg_graphql.shelf (id int primary key, label text);
  insert into ts_ext_pg_graphql.shelf values (1, 'top');
  r := graphql.resolve($q$ query { shelfCollection { edges { node { label } } } } $q$);
  assert r = '{"data": {"shelfCollection": {"edges": [{"node": {"label": "top"}}]}}}'::jsonb, 'new table is exposed: ' || r::text;
  drop table ts_ext_pg_graphql.shelf;
  r := graphql.resolve($q$ query { shelfCollection { edges { node { label } } } } $q$);
  assert r -> 'errors' is not null, 'dropped table is no longer exposed: ' || r::text;
end $$;
rollback;

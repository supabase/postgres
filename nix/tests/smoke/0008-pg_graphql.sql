-- pg_graphql: run a nested GraphQL query (4 levels deep with relations)
-- Covers a multi-level read (authors -> books -> chapters -> reviews)
-- and introspection: off by default, toggled by the @graphql schema comment.

begin;

set local role postgres;
create extension pgtap with schema extensions;
reset role;

select plan(8);

select obj_description('public'::regnamespace, 'pg_namespace') as orig_public_comment \gset

set session authorization postgres;

create extension pg_graphql;

select is(current_user::text, 'postgres', 'running as postgres');

create table authors (
  id int primary key,
  name text not null
);
create table books (
  id int primary key,
  author_id int not null references authors (id),
  title text not null,
  published_year int
);
create table chapters (
  id int primary key,
  book_id int not null references books (id),
  chapter_number int not null
);
create table reviews (
  id int primary key,
  chapter_id int not null references chapters (id),
  reviewer_name text not null,
  rating int not null,
  review_comment text not null
);

insert into authors values (1, 'Ada'), (2, 'Bob'), (3, 'Cy');
insert into books values
  (1, 1, 'A1', 2001),
  (2, 1, 'A2', 2003),
  (3, 1, 'A3', 2002),
  (4, 2, 'B1', 2010);
-- Book 2's chapters are inserted out of order.
insert into chapters values
  (1, 1, 1),
  (2, 1, 2),
  (3, 1, 3),
  (4, 2, 3),
  (5, 2, 1),
  (6, 2, 2),
  (7, 3, 1);
-- Chapters 5 and 7 get 3 reviews each (so `first: 2` truncates); chapter 6
-- has none (empty edges).
insert into reviews values
  (1, 5, 'Ann', 5, 'Great'),
  (2, 5, 'Ben', 4, 'Good'),
  (3, 5, 'Cat', 3, 'Fine'),
  (4, 7, 'Dan', 2, 'Meh'),
  (5, 7, 'Eve', 1, 'Bad'),
  (6, 7, 'Fay', 5, 'Top');

-- 4 levels: top 2 authors by id; per author the 2 newest books; per book the
-- first 2 chapters by number; per chapter the first 2 reviews by id (an
-- orderBy the hosted check lacked, added for determinism). Truncation shows as
-- hasNextPage = true at books (author 1), chapters (book 2) and reviews.
select is(
  graphql.resolve($$
    {
      authorsCollection(first: 2, orderBy: [{id: AscNullsLast}]) {
        edges {
          node {
            id
            name
            booksCollection(first: 2, orderBy: [{published_year: DescNullsLast}]) {
              pageInfo { hasNextPage }
              edges {
                node {
                  id
                  title
                  chaptersCollection(first: 2, orderBy: [{chapter_number: AscNullsLast}]) {
                    pageInfo { hasNextPage }
                    edges {
                      node {
                        id
                        chapter_number
                        reviewsCollection(first: 2, orderBy: [{id: AscNullsLast}]) {
                          pageInfo { hasNextPage }
                          edges { node { reviewer_name rating review_comment } }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  $$),
  '{
    "data": {
      "authorsCollection": {
        "edges": [
          {"node": {"id": 1, "name": "Ada", "booksCollection": {
            "pageInfo": {"hasNextPage": true},
            "edges": [
              {"node": {"id": 2, "title": "A2", "chaptersCollection": {
                "pageInfo": {"hasNextPage": true},
                "edges": [
                  {"node": {"id": 5, "chapter_number": 1, "reviewsCollection": {
                    "pageInfo": {"hasNextPage": true},
                    "edges": [
                      {"node": {"reviewer_name": "Ann", "rating": 5, "review_comment": "Great"}},
                      {"node": {"reviewer_name": "Ben", "rating": 4, "review_comment": "Good"}}
                    ]}}},
                  {"node": {"id": 6, "chapter_number": 2, "reviewsCollection": {
                    "pageInfo": {"hasNextPage": false},
                    "edges": []}}}
                ]}}},
              {"node": {"id": 3, "title": "A3", "chaptersCollection": {
                "pageInfo": {"hasNextPage": false},
                "edges": [
                  {"node": {"id": 7, "chapter_number": 1, "reviewsCollection": {
                    "pageInfo": {"hasNextPage": true},
                    "edges": [
                      {"node": {"reviewer_name": "Dan", "rating": 2, "review_comment": "Meh"}},
                      {"node": {"reviewer_name": "Eve", "rating": 1, "review_comment": "Bad"}}
                    ]}}}
                ]}}}
            ]}}},
          {"node": {"id": 2, "name": "Bob", "booksCollection": {
            "pageInfo": {"hasNextPage": false},
            "edges": [
              {"node": {"id": 4, "title": "B1", "chaptersCollection": {
                "pageInfo": {"hasNextPage": false},
                "edges": []}}}
            ]}}}
        ]
      }
    }
  }'::jsonb,
  'nested authors -> books -> chapters -> reviews read honours first and orderBy'
);

select is(
  graphql.resolve($$
    {
      booksCollection(
        filter: {published_year: {gte: 2002}}
        orderBy: [{published_year: DescNullsLast}]
      ) {
        edges { node { title } }
      }
    }
  $$),
  '{"data": {"booksCollection": {"edges": [
    {"node": {"title": "B1"}},
    {"node": {"title": "A2"}},
    {"node": {"title": "A3"}}
  ]}}}'::jsonb,
  'filter and orderBy on a collection'
);

select is(
  graphql.resolve($$
    mutation {
      insertIntoauthorsCollection(objects: [{id: 4, name: "Di"}]) {
        affectedCount
        records { id name }
      }
    }
  $$),
  '{"data": {"insertIntoauthorsCollection": {
    "affectedCount": 1,
    "records": [{"id": 4, "name": "Di"}]
  }}}'::jsonb,
  'insert mutation returns the new record'
);

select is(
  (select count(*) from authors where id = 4),
  1::bigint,
  'the mutation inserted the row'
);

select is(
  graphql.resolve('{ __schema { queryType { name } } }'),
  '{"data": null, "errors": [{"message": "Unknown field \"__schema\" on type Query"}]}'::jsonb,
  'introspection is disabled by default'
);

comment on schema public is e'@graphql({"introspection": true})';

select is(
  graphql.resolve('{ __schema { queryType { name } } __type(name: "authors") { kind } }'),
  '{"data": {"__schema": {"queryType": {"name": "Query"}}, "__type": {"kind": "OBJECT"}}}'::jsonb,
  'the introspection comment directive enables __schema and __type'
);

comment on schema public is :'orig_public_comment';

select is(
  graphql.resolve('{ __schema { queryType { name } } }'),
  '{"data": null, "errors": [{"message": "Unknown field \"__schema\" on type Query"}]}'::jsonb,
  'restoring the schema comment disables introspection again'
);

select * from finish();

rollback;

-- ext_pg_graphql verify: read-only. The GraphQL schema derived from the
-- populated tables resolves queries, relationships, filters and
-- introspection with literal expected JSON.
begin transaction read only;
set local search_path = ts_ext_pg_graphql;

do $$
declare
  r jsonb;
begin
  -- ordered collection with a nullable column
  r := graphql.resolve($q$ query { bookCollection(orderBy: [{id: AscNullsLast}]) { edges { node { id title pages } } } } $q$);
  assert r = '{"data": {"bookCollection": {"edges": [
      {"node": {"id": 1, "title": "Analytical Engines", "pages": 120}},
      {"node": {"id": 2, "title": "Notes on Notes", "pages": 80}},
      {"node": {"id": 3, "title": "The C Book", "pages": 272}},
      {"node": {"id": 4, "title": "Unix Tales", "pages": null}},
      {"node": {"id": 5, "title": "Bernoulli Numbers", "pages": 45}}]}}}'::jsonb,
    'bookCollection result: ' || r::text;

  -- filter, relationship (many-to-one) and nested collection (one-to-many)
  r := graphql.resolve($q$ query { bookCollection(filter: {pages: {gt: 100}}, orderBy: [{id: AscNullsLast}]) { edges { node { title author { name } } } } } $q$);
  assert r = '{"data": {"bookCollection": {"edges": [
      {"node": {"title": "Analytical Engines", "author": {"name": "Ada"}}},
      {"node": {"title": "The C Book", "author": {"name": "Brian"}}}]}}}'::jsonb,
    'filtered books with authors: ' || r::text;
  r := graphql.resolve($q$ query { authorCollection(filter: {id: {eq: 1}}) { edges { node { name bookCollection(orderBy: [{id: DescNullsLast}]) { edges { node { id } } } } } } } $q$);
  assert r = '{"data": {"authorCollection": {"edges": [{"node": {"name": "Ada", "bookCollection": {"edges": [
      {"node": {"id": 5}}, {"node": {"id": 2}}, {"node": {"id": 1}}]}}}]}}}'::jsonb,
    'author with nested books: ' || r::text;

  -- pagination
  r := graphql.resolve($q$ query { bookCollection(first: 2, orderBy: [{id: AscNullsLast}]) { edges { node { id } } pageInfo { hasNextPage } } } $q$);
  assert r = '{"data": {"bookCollection": {"edges": [{"node": {"id": 1}}, {"node": {"id": 2}}], "pageInfo": {"hasNextPage": true}}}}'::jsonb,
    'first: 2 page: ' || r::text;

  -- introspection reflects the table definitions
  r := graphql.resolve($q$ query { __type(name: "Book") { kind fields { name } } } $q$);
  assert r = '{"data": {"__type": {"kind": "OBJECT", "fields": [{"name": "nodeId"}, {"name": "id"}, {"name": "authorId"}, {"name": "title"}, {"name": "pages"}, {"name": "author"}]}}}'::jsonb,
    'Book type fields: ' || r::text;
  r := graphql.resolve($q$ query { __type(name: "Book") { fields { name type { kind name ofType { name } } } } } $q$);
  assert (select t -> 'type' from jsonb_array_elements(r #> '{data,__type,fields}') t where t ->> 'name' = 'title')
         = '{"kind": "NON_NULL", "name": null, "ofType": {"name": "String"}}'::jsonb, 'title is a non-null String: ' || r::text;
  assert (select t -> 'type' from jsonb_array_elements(r #> '{data,__type,fields}') t where t ->> 'name' = 'pages')
         = '{"kind": "SCALAR", "name": "Int", "ofType": null}'::jsonb, 'pages is a nullable Int: ' || r::text;

  -- errors are reported in the response, not raised
  r := graphql.resolve($q$ query { bookCollection { edges { node { nosuchcolumn } } } } $q$);
  assert r -> 'errors' -> 0 ->> 'message' like '%nosuchcolumn%', 'unknown field is reported as a GraphQL error: ' || r::text;
end $$;

commit;

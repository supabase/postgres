-- ext_pg_graphql exercise: self-contained. A private schema per backend holds
-- a small table; resolve a query, a mutation and an introspection query over
-- it, then reverse DDL. Rolled back, so nothing remains.

begin;
do $$
declare
  s text := 'tsx_ext_pg_graphql_' || pg_backend_pid();
  r jsonb;
begin
  execute format('create schema %I', s);
  execute format('comment on schema %I is %L', s, '@graphql({"inflect_names": true, "introspection": true})');
  execute format('create table %I.item (id int primary key, label text not null, qty int)', s);
  execute format('set local search_path = %I', s);

  insert into item (id, label, qty) values (1, 'a', 5), (2, 'b', 6);

  -- (a function-less schema: every query goes through graphql.resolve)
  r := graphql.resolve($q$ query { itemCollection(orderBy: [{id: DescNullsLast}]) { edges { node { id label qty } } } } $q$);
  assert r = '{"data": {"itemCollection": {"edges": [{"node": {"id": 2, "label": "b", "qty": 6}}, {"node": {"id": 1, "label": "a", "qty": 5}}]}}}'::jsonb,
    'itemCollection result: ' || r::text;

  r := graphql.resolve($q$ mutation { insertIntoItemCollection(objects: [{id: 3, label: "c"}]) { affectedCount records { id label qty } } } $q$);
  assert r = '{"data": {"insertIntoItemCollection": {"affectedCount": 1, "records": [{"id": 3, "label": "c", "qty": null}]}}}'::jsonb,
    'insert mutation result: ' || r::text;
  assert (select count(*) from item) = 3, 'mutation wrote a row';

  r := graphql.resolve($q$ query { __type(name: "Item") { kind fields { name } } } $q$);
  assert r = '{"data": {"__type": {"kind": "OBJECT", "fields": [{"name": "nodeId"}, {"name": "id"}, {"name": "label"}, {"name": "qty"}]}}}'::jsonb,
    'Item type via introspection: ' || r::text;

  -- DDL is reflected, and so is its reverse
  alter table item add column note text;
  r := graphql.resolve($q$ query { __type(name: "Item") { fields { name } } } $q$);
  assert r #> '{data,__type,fields}' @> '[{"name": "note"}]', 'added column visible: ' || r::text;
  alter table item drop column note;
  r := graphql.resolve($q$ query { __type(name: "Item") { fields { name } } } $q$);
  assert not (r #> '{data,__type,fields}' @> '[{"name": "note"}]'), 'dropped column gone: ' || r::text;
end $$;
rollback;

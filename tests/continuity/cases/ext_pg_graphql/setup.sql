-- ext_pg_graphql setup: pg_graphql (it always lives in its own `graphql`
-- schema) and two related tables in ts_ext_pg_graphql. pg_graphql builds its
-- GraphQL schema from the tables on the search_path, so later files put
-- ts_ext_pg_graphql on it. inflect_names pins the naming (Book, bookCollection)
-- independent of the extension version's default, and introspection is opt-in
-- per schema (without it __type/__schema are unknown fields). No rows.
create extension if not exists pg_graphql;

create schema ts_ext_pg_graphql;
comment on schema ts_ext_pg_graphql is e'@graphql({"inflect_names": true, "introspection": true})';

create table ts_ext_pg_graphql.author (
  id   int primary key,
  name text not null
);
create table ts_ext_pg_graphql.book (
  id        int primary key,
  author_id int not null references ts_ext_pg_graphql.author (id),
  title     text not null,
  pages     int
);

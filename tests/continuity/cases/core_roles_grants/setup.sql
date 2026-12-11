-- core_roles_grants setup: a table with the grant shapes a Supabase API uses.
-- Schema usage for the API roles, table-level grants that differ per role,
-- a column-level grant for anon, and a function whose EXECUTE is limited to one
-- role. No rows (populate.sql adds them).
create schema ts_core_roles_grants;

create table ts_core_roles_grants.items (
  id     int primary key,
  pub    text not null,
  secret text not null
);

create function ts_core_roles_grants.who() returns text
  language sql stable as $$ select current_user::text $$;
revoke all on function ts_core_roles_grants.who() from public;
grant execute on function ts_core_roles_grants.who() to authenticated;

grant usage on schema ts_core_roles_grants to anon, authenticated, service_role;
-- anon: column-level select only (no secret, no writes)
grant select (id, pub) on ts_core_roles_grants.items to anon;
-- authenticated: read, insert, update; no delete
grant select, insert, update on ts_core_roles_grants.items to authenticated;
-- service_role: everything
grant all on ts_core_roles_grants.items to service_role;

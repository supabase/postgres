-- core_role_settings setup: a customer role to hang settings on, plus a snapshot
-- table in schema ts_core_role_settings. Roles are cluster-wide, so the role is
-- created only if missing. DDL only; populate.sql sets the GUCs and fills the snapshot.
-- snap: one row per platform role (rolname, its role-level setconfig at populate
-- time, null if none) plus the pseudo-row '@database' holding the database-level
-- idle_session_timeout value (in setconfig[1]) that teardown restores.
create schema if not exists ts_core_role_settings;
create table if not exists ts_core_role_settings.snap (
  rolname text primary key,
  setconfig text[]
);
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'ts_core_role_settings_r') then
    create role ts_core_role_settings_r nologin;
  end if;
end $$;

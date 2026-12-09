-- migrate:up

-- Set up realtime
-- defaults to empty publication
create publication supabase_realtime;

-- Supabase super admin
alter user  supabase_admin with superuser createdb createrole replication bypassrls;

-- Supabase replication user
create user supabase_replication_admin with login replication;

-- Supabase etl user
create user supabase_etl_admin with login replication bypassrls;
grant pg_read_all_data to supabase_etl_admin;
grant create on database postgres to supabase_etl_admin;

-- Supabase read-only user
create role supabase_read_only_user with login bypassrls;
grant pg_read_all_data to supabase_read_only_user;

-- Extension namespacing
create schema if not exists extensions;
create extension if not exists "uuid-ossp"      with schema extensions;
create extension if not exists pgcrypto         with schema extensions;


-- Set up auth roles for the developer
create role anon                nologin noinherit;
create role authenticated       nologin noinherit; -- "logged in" user: web_user, app_user, etc
create role service_role        nologin noinherit bypassrls; -- allow developers to create JWT's that bypass their policies

create user authenticator noinherit;
grant anon              to authenticator;
grant authenticated     to authenticator;
grant service_role      to authenticator;
grant supabase_admin    to authenticator;

grant usage                     on schema public to postgres, anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to postgres, anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to postgres, anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to postgres, anon, authenticated, service_role;

-- Allow Extensions to be used in the API
grant usage                     on schema extensions to postgres, anon, authenticated, service_role;

-- Set up namespacing
alter user supabase_admin SET search_path TO public, extensions; -- don't include the "auth" schema

-- These are required so that the users receive grants whenever "supabase_admin" creates tables/function
alter default privileges for user supabase_admin in schema public grant all
    on sequences to postgres, anon, authenticated, service_role;
alter default privileges for user supabase_admin in schema public grant all
    on tables to postgres, anon, authenticated, service_role;
alter default privileges for user supabase_admin in schema public grant all
    on functions to postgres, anon, authenticated, service_role;

-- Set short statement/query timeouts for API roles
alter role anon set statement_timeout = '3s';
alter role authenticated set statement_timeout = '8s';

-- Supabase monitoring user: no password and can only connect via localhost,
-- reads every table bypassing RLS, read-only, owns nothing. 
do $$
begin
  if not exists (select from pg_roles where rolname = 'supabase_monitor_admin') then
    create role supabase_monitor_admin with login bypassrls;
    -- necessary permissions to read almost everything
    grant pg_read_all_data, pg_monitor to supabase_monitor_admin;
    -- even though the role is read-only, these settings add friction if someone tries to takeover the role
    alter role supabase_monitor_admin set default_transaction_read_only = on;
    alter role supabase_monitor_admin set transaction_read_only = on;
    -- blocks search_path exploits
    alter role supabase_monitor_admin set search_path = pg_catalog, pg_temp;
    -- timeout settings: insurance against expensive queries disrupting projects
    alter role supabase_monitor_admin set statement_timeout = '3s';
    alter role supabase_monitor_admin set lock_timeout = '3s';
    alter role supabase_monitor_admin set idle_in_transaction_session_timeout = '3s';
  end if;
end $$;

-- disables pg_stat_statements tracking (avoids polluting pg_stat_statements).
-- The GRANT lets the exporter pass -c pg_stat_statements.track=none at login; without it the login fails
grant set on parameter pg_stat_statements.track to supabase_monitor_admin;
alter role supabase_monitor_admin set pg_stat_statements.track = 'none';

-- disable auto_explain (avoids noisy logs)
alter role supabase_monitor_admin set auto_explain.log_min_duration = -1;

-- needed to change temp_file_limit for monitor. Avoids creating large temp files on user projects
grant set on parameter temp_file_limit to supabase_monitor_admin;

-- prevent database-wide `role` changes (ALTER DATABASE / ALTER ROLE ALL ... SET role) from impacting the role
alter role supabase_monitor_admin set role = 'supabase_monitor_admin';

-- allows role to read postgresql.conf and postgresql.auto.conf (ALTER SYSTEM). Necessary for checking if DB is in read-only state
grant select on pg_catalog.pg_file_settings to supabase_monitor_admin;
grant execute on function pg_catalog.pg_show_all_file_settings() to supabase_monitor_admin;

-- migrate:down

-- migrate:up
-- Login role for sql_exporter. pg_monitor covers the stats views and WAL/archive
-- functions; realtime.subscription is read through a SECURITY DEFINER function
-- because the realtime service creates that table after these migrations run.
do $$
begin
  if not exists (select from pg_roles where rolname = 'supa_monitoring') then
    create role supa_monitoring with login;
  end if;
end $$;

grant pg_monitor to supa_monitoring;
-- extensions.pg_stat_statements
grant usage on schema extensions to supa_monitoring;

alter role supa_monitoring set statement_timeout to '20s';
alter role supa_monitoring set lock_timeout to '2min';
alter role supa_monitoring set temp_file_limit to '100MB';
alter role supa_monitoring set jit to off;
alter role supa_monitoring set pg_stat_statements.track to 'none';

create schema if not exists supabase_monitoring;
revoke all on schema supabase_monitoring from public;
grant usage on schema supabase_monitoring to supa_monitoring;

create or replace function supabase_monitoring.realtime_subscription_counts(
  out postgres_changes_total_subscriptions bigint,
  out postgres_changes_client_subscriptions bigint
)
returns setof record
language plpgsql
security definer
set search_path = ''
as $$
begin
  if to_regclass('realtime.subscription') is null then
    return;
  end if;
  return query
    select count(1), count(distinct subscription_id) from realtime.subscription;
end;
$$;

revoke all on function supabase_monitoring.realtime_subscription_counts() from public;
grant execute on function supabase_monitoring.realtime_subscription_counts() to supa_monitoring;

-- migrate:down

BEGIN;
-- create net extension as supabase_admin
create extension if not exists pg_net with schema "extensions";

-- \ir migrations/db/init-scripts/00000000000003-post-setup.sql
grant usage on schema net TO postgres, anon, authenticated, service_role;
alter function net.http_get security definer;
alter function net.http_post security definer;
alter function net.http_get SET search_path = net;
alter function net.http_post SET search_path = net;
revoke all on function net.http_get from public;
revoke all on function net.http_post from public;
grant execute on function net.http_get TO postgres, anon, authenticated, service_role;
grant execute on function net.http_post TO postgres, anon, authenticated, service_role;

-- postgres role should have access
set local role postgres;
select net.http_get('http://localhost', null::jsonb, null::jsonb, 100);

-- authenticated role should have access
set local role authenticated;
select net.http_get('http://localhost', null::jsonb, null::jsonb, 100);
ROLLBACK;

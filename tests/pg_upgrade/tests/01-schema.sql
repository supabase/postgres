CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;
SELECT plan(26);

select has_schema('public');
select has_schema('auth');
select has_schema('storage');
select has_schema('realtime');
select has_schema('pgsodium');
select has_schema('vault');
select has_schema('extensions');

SELECT has_enum('public', 'continents', 'Enum continents should exist');

SELECT has_table('public', 'countries', 'Table countries should exist');
SELECT has_column('public', 'countries', 'id', 'Column id should exist');
SELECT has_column('public', 'countries', 'name', 'Column name should exist');
SELECT has_column('public', 'countries', 'iso2', 'Column iso2 should exist');
SELECT has_column('public', 'countries', 'iso3', 'Column iso3 should exist');
SELECT has_column('public', 'countries', 'continent', 'Column continent should exist');

SELECT has_materialized_view('public', 'european_countries', 'Materialized view european_countries should exist');

SELECT is(
    (SELECT evttags FROM pg_event_trigger WHERE evtname = 'issue_pg_graphql_access'),
    ARRAY['CREATE EXTENSION']::text[],
    'issue_pg_graphql_access should be rescoped to CREATE EXTENSION by the upgrade');
SELECT is(
    (SELECT evttags FROM pg_event_trigger WHERE evtname = 'issue_pg_cron_access'),
    ARRAY['CREATE EXTENSION']::text[],
    'issue_pg_cron_access should be rescoped to CREATE EXTENSION by the upgrade');
SELECT ok(
    (SELECT prosrc LIKE '%graphql.resolve%' FROM pg_proc
      WHERE proname = 'graphql' AND pronamespace = 'graphql_public'::regnamespace),
    'graphql_public.graphql should be the real wrapper after upgrade, not the placeholder');

SELECT has_function('extensions', 'apply_pg_net_grants', ARRAY[]::text[],
    'the upgrade ships extensions.apply_pg_net_grants to a project that never had it');
SELECT is(
    (SELECT evttags FROM pg_event_trigger WHERE evtname = 'issue_pg_net_access'),
    ARRAY['CREATE EXTENSION', 'ALTER EXTENSION']::text[],
    'issue_pg_net_access should fire on ALTER EXTENSION too after the upgrade');
SELECT is(
    (SELECT string_agg(a.grantee::regrole::text || ' by ' || a.grantor::regrole::text, ', ' ORDER BY a.grantee::regrole::text)
       FROM pg_namespace n, aclexplode(n.nspacl) a
      WHERE n.nspname = 'net' AND a.privilege_type = 'USAGE'
        AND a.grantee::regrole::text IN ('anon', 'authenticated', 'service_role')),
    'authenticated by postgres, service_role by postgres',
    'the upgrade hands the pg_net schema grants to postgres and does not bring back the revoked anon');
SELECT is(
    (SELECT string_agg(a.grantee::regrole::text || ' by ' || a.grantor::regrole::text, ', ' ORDER BY a.grantee::regrole::text)
       FROM pg_proc p, aclexplode(p.proacl) a
      WHERE p.oid = 'net.http_get'::regproc AND a.privilege_type = 'EXECUTE'
        AND a.grantee::regrole::text IN ('anon', 'authenticated', 'service_role')),
    'authenticated by postgres, service_role by postgres',
    'the upgrade hands the net.http_get grants to postgres and does not bring back the revoked anon');
SELECT is(
    (SELECT string_agg(g, ', ' ORDER BY g) FROM (SELECT c.relname || ': ' || CASE a.grantee WHEN 0 THEN 'PUBLIC' ELSE a.grantee::regrole::text END AS g
       FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace, aclexplode(c.relacl) a
      WHERE n.nspname = 'net' AND c.relkind = 'r' AND a.privilege_type = 'TRIGGER') t),
    '_http_response: postgres, _http_response: supabase_admin, http_request_queue: postgres, http_request_queue: supabase_admin',
    'the upgrade takes TRIGGER on the pg_net tables away from PUBLIC and leaves it with postgres');
SELECT ok(
    NOT has_table_privilege('public', 'net.http_request_queue', 'INSERT'),
    'pg_net no longer grants its queue to PUBLIC after the upgrade');
SELECT is(
    (SELECT string_agg(a.grantee::regrole::text || ' by ' || a.grantor::regrole::text, ', ' ORDER BY a.grantee::regrole::text)
       FROM pg_class c, aclexplode(c.relacl) a
      WHERE c.oid = 'net.http_request_queue'::regclass AND a.privilege_type = 'INSERT'
        AND a.grantee::regrole::text IN ('anon', 'authenticated', 'service_role')),
    'authenticated by postgres, service_role by postgres',
    'the upgrade gives the pg_net queue to the API roles through postgres and not to the revoked anon');
SET LOCAL ROLE authenticated;
SELECT lives_ok(
    $$SELECT net.http_get('http://localhost')$$,
    'authenticated can still queue a pg_net request after the upgrade');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;

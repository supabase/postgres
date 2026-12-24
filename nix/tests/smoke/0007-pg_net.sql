-- pg_net requests to HTTP mock server (nix/tests/http-mock-server.py)
-- as customer role (`postgres`).

-- Deliberately NOT wrapped in a transaction: pg_net only sends a request after
-- the transaction that queued it commits.

-- pg_net < 0.20.5 has a use-after-free in its macOS (kqueue) event loop.
-- Skip this file on macOS for affected versions so CI does not flake.
select
  version() like '%darwin%'
  and string_to_array(
    coalesce(
      (select extversion from pg_extension where extname = 'pg_net'),
      (select default_version from pg_available_extensions where name = 'pg_net')
    ),
    '.'
  )::int[] < array[0, 20, 5]
  as skip_pg_net \gset

\if :skip_pg_net
  begin;
  set local role postgres;
  create extension pgtap with schema extensions;
  reset role;
  select plan(1);
  select skip('pg_net < 0.20.5 segfaults on macOS (supabase/pg_net#260, supabase/postgres#2676)', 1);
  select * from finish();
  rollback;
  \quit
\endif

set session authorization postgres;

-- Created as `postgres` too. This file does not use a transaction, so it drops pgtap again at the end.
create extension pgtap with schema extensions;

select plan(8);

create extension pg_net;

create temp table smoke_pg_net_req (name text primary key, id bigint);

-- Queue three requests - get, post, and timeout (500ms against 3s delay)
insert into smoke_pg_net_req
select 'get', net.http_get(
  'http://localhost:' || (select value from test_config where key = 'http_mock_port') || '/get?smoke=1'
);

insert into smoke_pg_net_req
select 'post', net.http_post(
  'http://localhost:' || (select value from test_config where key = 'http_mock_port') || '/post',
  '{"smoke": "pg_net"}'::jsonb
);

insert into smoke_pg_net_req
select 'timeout', net.http_get(
  'http://localhost:' || (select value from test_config where key = 'http_mock_port') || '/delay/3',
  timeout_milliseconds := 500
);

select ok(
  (select count(*) from smoke_pg_net_req where id is not null) = 3,
  'postgres can queue pg_net requests and gets request ids'
);

-- Wait (up to ~30s) for all three responses.
do $$
declare
  i int := 0;
begin
  while i < 120 and (
    select count(*) from net._http_response r join smoke_pg_net_req q on q.id = r.id
  ) < 3 loop
    perform pg_sleep(0.25);
    i := i + 1;
  end loop;
end;
$$;

select is(
  (select r.status_code from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'get'),
  200,
  'GET response has status 200'
);

select is(
  (select r.content::jsonb -> 'args' -> 'smoke' ->> 0 from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'get'),
  '1',
  'GET response content echoes the query argument'
);

select is(
  (select r.status_code from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'post'),
  200,
  'POST response has status 200'
);

select is(
  (select r.content::jsonb -> 'json' from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'post'),
  '{"smoke": "pg_net"}'::jsonb,
  'POST response content echoes the JSON body'
);

select ok(
  (select not coalesce(r.timed_out, false) from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'get'),
  'successful request is not marked timed out'
);

select ok(
  (select r.timed_out from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'timeout'),
  'slow request is marked timed_out'
);

select ok(
  (select r.status_code is null and r.error_msg is not null from net._http_response r join smoke_pg_net_req q on q.id = r.id where q.name = 'timeout'),
  'timed out request has no status code and an error message'
);

select * from finish();

-- Drop what this file committed, so the next test starts from a clean project.
drop extension pg_net;
drop extension pgtap;
reset session authorization;

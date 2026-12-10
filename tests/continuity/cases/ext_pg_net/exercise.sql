-- ext_pg_net exercise: pg_net is exercised without any external network.
-- Requests go to a closed local port (127.0.0.1:1), an unresolvable name
-- (.invalid is reserved and never resolves) and an unsupported scheme; each
-- must come back through the background worker as a recorded
-- net._http_response row with an error and no HTTP status.
--
-- Part 1 and 2 never let the worker see a request (rolled back / rejected at
-- enqueue). Part 3 commits requests and polls (up to 30 s) for the worker.
-- Each run only reads and deletes its own response ids, so it is safe to run
-- concurrently. Deliberately NOT done: bad timeout/headers values (these wedge
-- the worker, see the report), net.worker_restart() (would disturb concurrent
-- runs), asserting on the contents of net.http_request_queue after commit.
--
-- Part 5 is OPTIONAL: it runs only when CONTINUITY_ECHO_URL names an HTTP echo
-- server (see "Optional echo server" in tests/continuity/README.md) and checks
-- real 2xx behaviour through the worker. The server must be reachable from the
-- database server, not from the psql client.

-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'pg_net') as need \gset
\if :need
do $$
begin
  create extension if not exists pg_net;
exception when duplicate_object or unique_violation then null;
end $$;
\endif



-- 1. Configuration the platform ships: the worker must run as the unprivileged
--    `postgres` role (see nix/tests/sql/pg_net_worker_privileges.sql).
do $$
begin
  assert current_setting('pg_net.username') = 'postgres',
    'pg_net.username should be postgres, got ' || current_setting('pg_net.username');
  assert current_setting('pg_net.database_name') <> '',
    'pg_net.database_name should be set';
  assert (select count(*) from pg_extension where extname = 'pg_net') = 1, 'pg_net is not installed';
  assert (select count(*) from pg_proc
           where pronamespace = 'net'::regnamespace
             and proname in ('http_get', 'http_post', 'http_delete')) = 3,
    'net.http_get/http_post/http_delete should each exist exactly once';
end $$;

-- 2. What an enqueued request looks like. The transaction is rolled back, so
--    the worker never sees these rows and the queue is deterministic.
begin;
do $$
declare
  gid bigint; pid bigint; did bigint;
  q record;
begin
  gid := net.http_get('http://127.0.0.1:1/g', params => '{"z":"1","a":"b c"}');
  select * into q from net.http_request_queue where id = gid;
  assert q.method = 'GET', 'GET request queued as method ' || q.method;
  assert q.url = 'http://127.0.0.1:1/g?a=b%20c&z=1',
    'params are url-encoded and appended in key order, got ' || q.url;
  assert q.timeout_milliseconds = 5000, 'default timeout is 5000, got ' || q.timeout_milliseconds;
  assert q.headers = '{}'::jsonb, 'default GET headers are empty, got ' || q.headers;
  assert q.body is null, 'GET has no body';

  pid := net.http_post('http://127.0.0.1:1/p', '{"k":[1,2]}', headers => '{"X-T":"v","Content-Type":"application/json"}', timeout_milliseconds => 1234);
  select * into q from net.http_request_queue where id = pid;
  assert q.method = 'POST', 'POST request queued as method ' || q.method;
  assert q.timeout_milliseconds = 1234, 'explicit timeout kept, got ' || q.timeout_milliseconds;
  assert q.headers = '{"X-T":"v","Content-Type":"application/json"}'::jsonb, 'headers kept, got ' || q.headers;
  assert convert_from(q.body, 'utf8')::jsonb = '{"k":[1,2]}'::jsonb, 'post body kept as json bytes';

  pid := net.http_post('http://127.0.0.1:1/p', '{"k":1}');
  select * into q from net.http_request_queue where id = pid;
  assert q.headers = '{"Content-Type":"application/json"}'::jsonb,
    'default POST header is a json content type, got ' || q.headers;

  did := net.http_delete('http://127.0.0.1:1/d?x=1', params => '{"y":"2"}');
  select * into q from net.http_request_queue where id = did;
  assert q.method = 'DELETE', 'DELETE request queued as method ' || q.method;
  assert q.url = 'http://127.0.0.1:1/d?x=1&y=2', 'existing query string is extended, got ' || q.url;

  assert gid < pid and pid < did, 'request ids increase';
end $$;
rollback;

-- 3. Argument validation that fails at enqueue time, with nothing queued.
do $$
declare
  before_max bigint := coalesce((select max(id) from net.http_request_queue), 0);
begin
  begin
    perform net.http_get('not a url');
    assert false, 'a malformed url must be rejected at enqueue';
  exception when assert_failure then raise;
  when others then
    assert sqlerrm like 'invalid URL%', 'malformed url error text was: ' || sqlerrm;
  end;

  begin
    perform net.http_get(null);
    assert false, 'a null url must be rejected at enqueue';
  exception when assert_failure then raise;
  when not_null_violation then null;
  end;

  begin
    perform net.http_post('http://127.0.0.1:1/', 'not json'::jsonb);
    assert false, 'a non-json body must be rejected';
  exception when assert_failure then raise;
  when invalid_text_representation then null;
  end;
end $$;

-- 4. Real requests through the background worker. Each is committed (so the
--    worker can see it) before polling. Requests made as anon/authenticated
--    check that the API roles can enqueue and that their requests get
--    processed.
create temp table tsx_ext_pg_net_ids (id bigint primary key, label text not null);

select net.http_get('http://127.0.0.1:1/get') as id \gset
insert into tsx_ext_pg_net_ids values (:id, 'get, closed port');
select net.http_post('http://127.0.0.1:1/post', '{"a":1}') as id \gset
insert into tsx_ext_pg_net_ids values (:id, 'post, closed port');
select net.http_delete('http://127.0.0.1:1/del') as id \gset
insert into tsx_ext_pg_net_ids values (:id, 'delete, closed port');
select net.http_get('http://tsx-ext-pg-net.invalid/') as id \gset
insert into tsx_ext_pg_net_ids values (:id, 'get, unresolvable host');
select net.http_get('ftp://127.0.0.1:1/') as id \gset
insert into tsx_ext_pg_net_ids values (:id, 'get, unsupported scheme');

set role anon;
select net.http_get('http://127.0.0.1:1/as-anon') as id \gset
reset role;
insert into tsx_ext_pg_net_ids values (:id, 'get as anon');
set role authenticated;
select net.http_get('http://127.0.0.1:1/as-authenticated') as id \gset
reset role;
insert into tsx_ext_pg_net_ids values (:id, 'get as authenticated');
set role service_role;
select net.http_post('http://127.0.0.1:1/as-service-role', '{"a":1}') as id \gset
reset role;
insert into tsx_ext_pg_net_ids values (:id, 'post as service_role');

do $$
declare
  deadline timestamptz := clock_timestamp() + interval '30 seconds';
  pending int;
  r record;
begin
  loop
    select count(*) into pending from tsx_ext_pg_net_ids t
     where not exists (select 1 from net._http_response x where x.id = t.id);
    exit when pending = 0 or clock_timestamp() > deadline;
    perform pg_sleep(0.25);
  end loop;
  assert pending = 0,
    pending || ' of 8 requests got no net._http_response row within 30 s (is the pg_net worker running?)';

  for r in
    select t.label, x.status_code, x.error_msg, x.timed_out
      from tsx_ext_pg_net_ids t join net._http_response x using (id) order by t.id
  loop
    assert r.error_msg is not null, r.label || ': error_msg should be set';
    assert r.status_code is null, r.label || ': status_code should be null, got ' || r.status_code;
    assert r.timed_out is not true, r.label || ': should be a failure, not a timeout';
  end loop;

  assert (select count(*) from net.http_request_queue q join tsx_ext_pg_net_ids t using (id)) = 0,
    'processed requests should have left the queue';
end $$;

delete from net._http_response where id in (select id from tsx_ext_pg_net_ids);
drop table tsx_ext_pg_net_ids;

-- 5. Optional: real 2xx behaviour against an echo server (CONTINUITY_ECHO_URL,
--    base URL without a trailing slash). Asserts only on the echo contract in
--    the README: args/headers/url (+ data/json for POST) as JSON objects, header
--    names compared case-insensitively, query/header values either a string or
--    a one-element array. Every request carries this backend's pid, so
--    concurrent copies stay apart.
\getenv echo_url CONTINUITY_ECHO_URL
\if :{?echo_url} \else \set echo_url '' \endif
select rtrim(:'echo_url', '/') as echo_url, (rtrim(:'echo_url', '/') = '') as echo_skip,
       pg_backend_pid() as me \gset
-- pg_net < 0.20.5 has a use-after-free in its macOS (kqueue) event loop that real
-- responses trigger (supabase/pg_net#260, supabase/postgres#2676); same rule as
-- nix/tests/smoke/0007-pg_net.sql, so this turns itself back on once pg_net is upgraded
select version() like '%darwin%'
       and string_to_array(
         coalesce((select extversion from pg_extension where extname = 'pg_net'),
                  (select default_version from pg_available_extensions where name = 'pg_net')),
         '.')::int[] < array[0, 20, 5] as echo_unsafe \gset
\if :echo_skip
  \echo continuity: ext_pg_net echo-server checks skipped (CONTINUITY_ECHO_URL not set)
\elif :echo_unsafe
  \echo continuity: ext_pg_net echo-server checks skipped (pg_net < 0.20.5 crashes on macOS)
\else
create temp table tsx_ext_pg_net_echo (id bigint primary key, label text not null);

insert into tsx_ext_pg_net_echo
  select net.http_get(:'echo_url' || '/get', params => jsonb_build_object('tsx_pid', :me::text, 'q', 'a b')), 'get';
insert into tsx_ext_pg_net_echo
  select net.http_get(:'echo_url' || '/headers', headers => jsonb_build_object('X-Tsx-Echo', 'pid-' || :me)), 'headers';
insert into tsx_ext_pg_net_echo
  select net.http_post(:'echo_url' || '/post?tsx_pid=' || :me, jsonb_build_object('tsx', :me, 'k', jsonb_build_array(1, 2))), 'post';
insert into tsx_ext_pg_net_echo
  select net.http_get(:'echo_url' || '/anything/tsx-' || :me || '?x=1'), 'anything';
insert into tsx_ext_pg_net_echo
  select net.http_get(:'echo_url' || '/delay/1'), 'delay within the default timeout';
insert into tsx_ext_pg_net_echo
  select net.http_get(:'echo_url' || '/delay/2', timeout_milliseconds => 500), 'delay beyond a 500 ms timeout';

do $$
declare
  deadline timestamptz := clock_timestamp() + interval '30 seconds';
  me text := pg_backend_pid()::text;
  pending int;
  r record;
  body jsonb;
begin
  loop
    select count(*) into pending from tsx_ext_pg_net_echo t
     where not exists (select 1 from net._http_response x where x.id = t.id);
    exit when pending = 0 or clock_timestamp() > deadline;
    perform pg_sleep(0.25);
  end loop;
  assert pending = 0,
    pending || ' of 6 echo requests got no net._http_response row within 30 s (is the echo server reachable from the database server?)';

  -- 2xx responses: status, JSON content type, JSON object body
  for r in
    select t.label, x.status_code, x.error_msg, x.content_type, x.content
      from tsx_ext_pg_net_echo t join net._http_response x using (id)
     where t.label <> 'delay beyond a 500 ms timeout'
  loop
    assert r.status_code = 200, r.label || ': status_code should be 200, got ' || coalesce(r.status_code::text, 'null') || ' (' || coalesce(r.error_msg, '') || ')';
    assert r.error_msg is null, r.label || ': error_msg should be null, got ' || r.error_msg;
    assert r.content_type ilike 'application/json%', r.label || ': content type should be json, got ' || coalesce(r.content_type, 'null');
    assert jsonb_typeof(r.content::jsonb) = 'object', r.label || ': body should be a json object';
  end loop;

  -- GET /get echoes query args
  select content::jsonb into body from net._http_response where id = (select id from tsx_ext_pg_net_echo where label = 'get');
  assert (jsonb_path_query_first(body, '$.args.tsx_pid[*]') #>> '{}') = me, 'get: args.tsx_pid should echo ' || me || ', got ' || body::text;
  assert (jsonb_path_query_first(body, '$.args.q[*]') #>> '{}') = 'a b', 'get: args.q should echo "a b", got ' || body::text;
  assert body #>> '{url}' like '%/get?%tsx_pid=' || me || '%', 'get: url should be the full request url, got ' || coalesce(body #>> '{url}', 'null');

  -- GET /headers echoes request headers (names compared case-insensitively)
  select content::jsonb into body from net._http_response where id = (select id from tsx_ext_pg_net_echo where label = 'headers');
  assert (select count(*) from jsonb_each(body -> 'headers') h
           where lower(h.key) = 'x-tsx-echo'
             and (jsonb_path_query_first(h.value, '$[*]') #>> '{}') = 'pid-' || me) = 1,
    'headers: x-tsx-echo should be echoed as pid-' || me || ', got ' || (body -> 'headers')::text;

  -- POST /post echoes the json body
  select content::jsonb into body from net._http_response where id = (select id from tsx_ext_pg_net_echo where label = 'post');
  assert (jsonb_path_query_first(body, '$.args.tsx_pid[*]') #>> '{}') = me, 'post: args.tsx_pid should echo ' || me || ', got ' || body::text;
  assert body -> 'json' = jsonb_build_object('tsx', me::int, 'k', jsonb_build_array(1, 2)), 'post: json should echo the request body, got ' || body::text;
  assert (body ->> 'data')::jsonb = body -> 'json', 'post: data should be the raw body, got ' || coalesce(body ->> 'data', 'null');
  assert exists (select 1 from jsonb_each(body -> 'headers') h
                  where lower(h.key) = 'content-type' and (jsonb_path_query_first(h.value, '$[*]') #>> '{}') ilike 'application/json%'),
    'post: the json content type should be echoed in headers';

  -- GET /anything/... echoes path and query
  select content::jsonb into body from net._http_response where id = (select id from tsx_ext_pg_net_echo where label = 'anything');
  assert (jsonb_path_query_first(body, '$.args.x[*]') #>> '{}') = '1', 'anything: args.x should echo 1, got ' || body::text;
  assert body #>> '{url}' like '%/anything/tsx-' || me || '?%x=1%', 'anything: url should include path and query, got ' || coalesce(body #>> '{url}', 'null');

  -- a request slower than its timeout is a recorded timeout, not a response
  select x.status_code, x.error_msg, x.timed_out into r
    from net._http_response x where id = (select id from tsx_ext_pg_net_echo where label = 'delay beyond a 500 ms timeout');
  assert r.status_code is null, 'timeout: status_code should be null, got ' || r.status_code;
  assert r.error_msg is not null, 'timeout: error_msg should be set';
  assert r.timed_out is true, 'timeout: timed_out should be true';
end $$;

delete from net._http_response where id in (select id from tsx_ext_pg_net_echo);
drop table tsx_ext_pg_net_echo;
\endif

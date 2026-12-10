-- core_supabase_helpers exercise: the auth.* helpers and the extensions schema,
-- as postgres (and the API roles via set local role) see them. Mostly stateless.
-- Rolled back; per-backend names so copies can run concurrently.
--
-- Discovered on the published 15.20/17.12 images: auth.uid(), auth.role() and
-- auth.email() exist and read ONLY the legacy per-claim settings
-- (request.jwt.claim.sub / .role / .email); they do not read the JSON
-- request.jwt.claims setting. auth.jwt() and the storage.* helper functions
-- are NOT in the images (the auth/storage services install them in hosted
-- projects), so they are asserted only if present.
begin;

-- nothing set: helpers return NULL, not an error
do $$
begin
  assert auth.uid() is null, 'auth.uid() is null without claims';
  assert auth.role() is null, 'auth.role() is null without claims';
  assert auth.email() is null, 'auth.email() is null without claims';
end $$;

-- legacy per-claim settings
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true),
       set_config('request.jwt.claim.role', 'authenticated', true),
       set_config('request.jwt.claim.email', 'a@example.com', true) \gset
do $$
begin
  assert auth.uid() = '11111111-1111-1111-1111-111111111111'::uuid, format('auth.uid() = %s', auth.uid());
  assert auth.role() = 'authenticated', format('auth.role() = %s', auth.role());
  assert auth.email() = 'a@example.com', format('auth.email() = %s', auth.email());
end $$;

-- the helpers are callable by the API roles, which is how RLS policies use them
set local role anon;
do $$ begin assert auth.uid() = '11111111-1111-1111-1111-111111111111'::uuid, 'anon can call auth.uid()'; end $$;
reset role;
set local role authenticated;
do $$ begin assert auth.role() = 'authenticated' and auth.email() = 'a@example.com', 'authenticated can call auth.role()/auth.email()'; end $$;
reset role;

-- empty string is treated as unset
select set_config('request.jwt.claim.sub', '', true) \gset
do $$ begin assert auth.uid() is null, 'empty sub gives null uid'; end $$;

-- JSON claims, only where auth.jwt() exists
select to_regprocedure('auth.jwt()') is not null as has_jwt \gset
\if :has_jwt
select set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222222","role":"authenticated","email":"b@example.com"}', true) \gset
do $$
begin
  assert auth.jwt() ->> 'email' = 'b@example.com', format('auth.jwt() email: %s', auth.jwt());
  assert auth.jwt() ->> 'sub' = '22222222-2222-2222-2222-222222222222', 'auth.jwt() sub';
end $$;
\endif

-- storage helpers, only where present (hosted projects)
select to_regprocedure('storage.foldername(text)') is not null as has_storage \gset
\if :has_storage
do $$
begin
  assert storage.foldername('a/b/c.txt') = array['a', 'b'], format('storage.foldername: %s', storage.foldername('a/b/c.txt'));
  assert storage.filename('a/b/c.txt') = 'c.txt', 'storage.filename';
  assert storage.extension('a/b/c.txt') = 'txt', 'storage.extension';
end $$;
\endif

-- extensions schema: on the search path, usable by API roles, postgres can create objects there
do $$
declare
  f text := 'tsx_core_supabase_helpers_' || pg_backend_pid();
  n int;
begin
  assert current_schemas(false)::text[] @> array['extensions'], 'extensions is on the search_path';
  execute format('create function extensions.%I() returns int language sql as ''select 42''', f);
  execute format('create table extensions.%I (a int)', f || '_t');
  execute format('select %I()', f) into n;
  assert n = 42, format('function created in extensions resolves unqualified, got %s', n);
  execute format('select count(*) from %I', f || '_t');
  assert has_function_privilege('anon', format('extensions.%I()', f), 'execute'), 'function privileges default to PUBLIC execute';
end $$;
rollback;

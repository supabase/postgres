-- core_role_settings exercise: the session environment as postgres sees it.
-- (A role's own settings apply at login, not on SET ROLE, so what can be
-- observed here is the postgres session itself.) Read-only/rolled back.
begin;
do $$
declare
  t text := 'tsx_core_role_settings_' || pg_backend_pid();
begin
  -- public and extensions are searched; extensions objects resolve unqualified
  assert current_schemas(false)::text[] @> array['public', 'extensions'],
         format('public and extensions must be on postgres''s search_path, got %s', current_schemas(false));
  -- unqualified CREATE lands in public (no per-user schema, and no literal "$user" schema in the way)
  execute format('create table %I (a int)', t);
  assert (select relnamespace::regnamespace::text from pg_class where relname = t) = 'public',
         'unqualified create table must land in public';
end $$;
rollback;

-- core_rls setup: row level security the way PostgREST/Supabase APIs use it.
-- A table with an owner column, RLS enabled, per-command policies for role
-- authenticated keyed on the JWT 'sub' claim (read from the request.jwt.claims
-- GUC exactly as PostgREST sets it; no auth schema, no auth.uid()), and table
-- grants to anon and authenticated. anon has grants but no policy, so it sees
-- nothing. No rows (populate.sql adds them).
create schema ts_core_rls;

create table ts_core_rls.notes (
  id    int primary key,
  owner uuid not null,
  body  text not null
);

alter table ts_core_rls.notes enable row level security;

create policy notes_select on ts_core_rls.notes for select to authenticated
  using (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid);
create policy notes_insert on ts_core_rls.notes for insert to authenticated
  with check (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid);
create policy notes_update on ts_core_rls.notes for update to authenticated
  using (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid)
  with check (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid);
create policy notes_delete on ts_core_rls.notes for delete to authenticated
  using (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid);

grant usage on schema ts_core_rls to anon, authenticated;
grant select, insert, update, delete on ts_core_rls.notes to anon, authenticated;

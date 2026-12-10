-- core_rls exercise: self-contained RLS on a table of its own; uses nothing
-- from setup/populate. Rolled back; safe to run concurrently (names carry the
-- backend pid).
begin;
do $$
declare
  s text := 'tsx_core_rls_' || pg_backend_pid();
  a text := '11111111-1111-1111-1111-111111111111';
  b text := '22222222-2222-2222-2222-222222222222';
  n bigint;
begin
  execute format('create schema %I', s);
  execute format('create table %I.t (id int primary key, owner uuid not null, v int not null)', s);
  execute format('alter table %I.t enable row level security', s);
  execute format($p$create policy p on %I.t for all to authenticated
    using (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid)
    with check (owner = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid)$p$, s);
  execute format('grant usage on schema %I to authenticated, anon', s);
  execute format('grant select, insert, update, delete on %I.t to authenticated, anon', s);
  execute format('insert into %I.t select i, case when i %% 2 = 0 then %L else %L end::uuid, i from generate_series(1, 10) s (i)', s, a, b);

  -- owner (postgres) sees everything
  execute format('select count(*) from %I.t', s) into n;
  assert n = 10, format('table owner sees %s rows, expected 10', n);

  -- sub a sees the 5 even rows
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', a)::text, true);
  set local role authenticated;
  execute format('select count(*) from %I.t', s) into n;
  assert n = 5, format('sub a sees %s rows, expected 5', n);
  execute format('select count(*) from %I.t where id %% 2 = 1', s) into n;
  assert n = 0, format('sub a sees %s of b''s rows', n);
  execute format('update %I.t set v = -v', s);
  get diagnostics n = row_count;
  assert n = 5, format('sub a updated %s rows, expected 5', n);
  begin
    execute format('insert into %I.t values (100, %L, 0)', s, b);
    raise exception 'sub a must not insert rows for b';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- sub b sees the other 5, untouched by a's update
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', b)::text, true);
  set local role authenticated;
  execute format('select count(*) from %I.t where v > 0', s) into n;
  assert n = 5, format('sub b sees %s positive rows, expected 5', n);
  execute format('delete from %I.t', s);
  get diagnostics n = row_count;
  assert n = 5, format('sub b deleted %s rows, expected 5', n);
  reset role;

  -- anon sees nothing
  set local role anon;
  execute format('select count(*) from %I.t', s) into n;
  assert n = 0, format('anon sees %s rows, expected 0', n);
  reset role;

  execute format('select count(*) from %I.t', s) into n;
  assert n = 5, format('after b''s delete the owner sees %s rows, expected 5', n);
end $$;
rollback;

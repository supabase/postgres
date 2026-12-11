-- core_rls touch: writes through the existing table and policies as
-- authenticated, asserts the effects, then rolls back so verify.sql still passes.
begin;
set local role authenticated;
set local request.jwt.claims = '{"role":"authenticated","sub":"aaaaaaaa-0000-0000-0000-000000000001"}';
do $$
declare
  n bigint;
begin
  -- own insert works
  insert into ts_core_rls.notes (id, owner, body)
  values (1001, 'aaaaaaaa-0000-0000-0000-000000000001', 'mine');
  assert (select count(*) from ts_core_rls.notes) = 5, 'own row visible after insert (4 + 1)';

  -- inserting for someone else is denied by WITH CHECK
  begin
    insert into ts_core_rls.notes (id, owner, body)
    values (1002, 'aaaaaaaa-0000-0000-0000-000000000002', 'forged');
    raise exception 'WITH CHECK should have rejected an insert for another owner';
  exception when insufficient_privilege then null;
  end;

  -- other users' rows: update and delete touch nothing
  update ts_core_rls.notes set body = 'hijacked' where id = 2;
  get diagnostics n = row_count;
  assert n = 0, format('update of another owner''s row affected %s rows', n);
  delete from ts_core_rls.notes where id = 3;
  get diagnostics n = row_count;
  assert n = 0, format('delete of another owner''s row affected %s rows', n);

  -- own update works; handing the row to someone else is denied by WITH CHECK
  update ts_core_rls.notes set body = 'edited' where id = 1;
  get diagnostics n = row_count;
  assert n = 1, format('own update affected %s rows', n);
  assert (select body from ts_core_rls.notes where id = 1) = 'edited', 'own update visible';
  begin
    update ts_core_rls.notes set owner = 'aaaaaaaa-0000-0000-0000-000000000002' where id = 4;
    raise exception 'WITH CHECK should have rejected giving a row away';
  exception when insufficient_privilege then null;
  end;

  -- own delete works
  delete from ts_core_rls.notes where id = 7;
  get diagnostics n = row_count;
  assert n = 1, format('own delete affected %s rows', n);
  assert (select count(*) from ts_core_rls.notes) = 4, 'own rows: 4 + 1 inserted - 1 deleted';
end $$;
reset role;

-- anon cannot write even though it holds the grants
set local role anon;
do $$
begin
  begin
    insert into ts_core_rls.notes (id, owner, body)
    values (1003, 'aaaaaaaa-0000-0000-0000-000000000001', 'anon');
    raise exception 'anon insert should have been rejected';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- the owner sees the net effect on the whole table
do $$
begin
  assert (select count(*) from ts_core_rls.notes) = 12, '12 rows: +1 inserted -1 deleted';
  assert (select body from ts_core_rls.notes where id = 2) = 'note 2', 'other owner''s row unchanged';
  assert (select count(*) from ts_core_rls.notes where id = 3) = 1, 'other owner''s row still exists';
end $$;
rollback;

-- core_roles_grants touch: write through the existing table as each API role,
-- asserting the grants allow/deny the right things; rolled back so verify still passes.
begin;

set local role authenticated;
do $$
begin
  insert into ts_core_roles_grants.items values (100, 'pub 100', 'secret 100');
  update ts_core_roles_grants.items set secret = 'changed' where id = 1;
  assert (select secret from ts_core_roles_grants.items where id = 1) = 'changed', 'authenticated update visible';
  assert (select count(*) from ts_core_roles_grants.items) = 4, 'authenticated insert visible';
  begin
    delete from ts_core_roles_grants.items where id = 100;
    raise exception 'authenticated must not delete';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role anon;
do $$
begin
  begin
    insert into ts_core_roles_grants.items values (101, 'x', 'x');
    raise exception 'anon must not insert';
  exception when insufficient_privilege then null;
  end;
  begin
    update ts_core_roles_grants.items set pub = 'x' where id = 1;
    raise exception 'anon must not update';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set local role service_role;
do $$
declare n bigint;
begin
  delete from ts_core_roles_grants.items where id = 100;
  get diagnostics n = row_count;
  assert n = 1, format('service_role deleted %s rows, expected 1', n);
  update ts_core_roles_grants.items set pub = 'sr' where id = 2;
  assert (select pub from ts_core_roles_grants.items where id = 2) = 'sr', 'service_role update visible';
end $$;
reset role;

do $$
begin
  assert (select count(*) from ts_core_roles_grants.items) = 3, 'net effect: 3 rows';
end $$;
rollback;

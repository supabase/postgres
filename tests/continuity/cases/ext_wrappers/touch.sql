-- ext_wrappers touch: changes the objects populate/setup created (server and
-- mapping options, foreign tables, grants, the vault reference), asserts the
-- effect, then rolls back so verify.sql still passes.
begin;
set local search_path = ts_ext_wrappers, extensions, public;

do $$
declare
  v text;
  msg text;
  sid uuid;
begin
  select extversion into v from pg_extension where extname = 'wrappers';

  -- server and user mapping options through the existing objects
  alter server ts_ext_wrappers_hw_srv options (set greeting 'yo', add extra '1', drop region);
  assert (select srvoptions from pg_foreign_server where srvname = 'ts_ext_wrappers_hw_srv')
         = array['greeting=yo', 'extra=1'],
         'altered hw server options, got ' || (select srvoptions::text from pg_foreign_server where srvname = 'ts_ext_wrappers_hw_srv');
  alter user mapping for postgres server ts_ext_wrappers_hw_srv options (set user 'other');
  assert (select umoptions from pg_user_mappings where srvname = 'ts_ext_wrappers_hw_srv' and usename = 'postgres')
         = array['user=other'], 'altered user mapping options';
  -- still served by the handler after the options change
  assert (select col from ts_ext_wrappers.hw_table) = 'Hello world', 'hello_world row after server options change';

  -- a modifying statement reaches the wrapper and is rejected cleanly (the
  -- table has no rowid_column), not with a crash
  begin
    insert into ts_ext_wrappers.hw_table values (1, 'x');
    assert false, 'insert through a hello_world foreign table without rowid_column must fail';
  exception when others then
    null;
  end;

  -- new foreign table on the existing server, column changes, drop
  create foreign table ts_ext_wrappers.stripe_products (id text, name text)
    server ts_ext_wrappers_stripe_srv options (object 'products');
  alter foreign table ts_ext_wrappers.stripe_products add column active boolean;
  assert (select count(*) from pg_attribute where attrelid = 'ts_ext_wrappers.stripe_products'::regclass
             and attnum > 0 and not attisdropped) = 3, 'column added to a foreign table';
  alter foreign table ts_ext_wrappers.stripe_customers alter column email options (set column_name 'mail');
  assert (select attfdwoptions from pg_attribute where attrelid = 'ts_ext_wrappers.stripe_customers'::regclass
             and attname = 'email') = array['column_name=mail'], 'column option updated';
  drop foreign table ts_ext_wrappers.stripe_products;
  assert to_regclass('ts_ext_wrappers.stripe_products') is null, 'foreign table dropped';

  -- grants and revokes on the foreign objects
  revoke select on ts_ext_wrappers.hw_table from anon;
  assert not has_table_privilege('anon', 'ts_ext_wrappers.hw_table', 'select'), 'select revoked from anon';
  grant usage on foreign server ts_ext_wrappers_stripe_srv to anon;
  assert has_server_privilege('anon', 'ts_ext_wrappers_stripe_srv', 'usage'), 'usage granted on stripe server';

  -- the vault reference follows the secret: a new secret and a missing one
  if string_to_array(v, '.')::int[] >= '{0,5,0}'::int[] then
    sid := vault.create_secret('sk_test_touch_literal', 'ts_ext_wrappers_touch_key');
    execute format('alter server ts_ext_wrappers_stripe_srv options (set api_key_id %L)', sid);
    begin
      perform count(*) from ts_ext_wrappers.stripe_customers;
      assert false, 'selecting stripe_customers must fail: the remote is unreachable';
    exception when others then
      get stacked diagnostics msg = message_text;
      assert msg not ilike '%vault%', 'a freshly created secret must resolve, but the error was: ' || msg;
    end;

    alter server ts_ext_wrappers_stripe_srv options (set api_key_id '00000000-0000-0000-0000-000000000000');
    begin
      perform count(*) from ts_ext_wrappers.stripe_customers;
      assert false, 'selecting stripe_customers must fail: the secret does not exist';
    exception when others then
      get stacked diagnostics msg = message_text;
      assert msg ilike '%vault%', 'a missing secret must fail in the vault lookup, but the error was: ' || msg;
    end;
  end if;
end $$;
rollback;

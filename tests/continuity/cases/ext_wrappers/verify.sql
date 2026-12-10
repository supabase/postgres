-- ext_wrappers verify: read-only. Foreign data wrappers, servers, user mapping,
-- foreign tables, grants and the vault reference created by setup and populate are
-- intact, and the vault lookup still works. All state is on the stripe wrapper;
-- hello_world is exercise-only (it blocks platform major upgrades, see setup.sql).
-- Not covered (needs external services): any real remote data fetch.
begin transaction read only;
set local search_path = ts_ext_wrappers, extensions, public;

do $$
declare
  v text;
  ref text;
  msg text;
begin
  -- the FDW is bound to the extension's own handler and validator, which
  -- are members of the extension, and postgres owns the FDW
  assert (select count(*) from pg_foreign_data_wrapper
           where fdwname = 'ts_ext_wrappers_stripe'
             and fdwowner = 'postgres'::regrole and fdwoptions is null) = 1,
         'the FDW exists, owned by postgres, without options';
  assert not exists (select 1 from pg_foreign_data_wrapper where fdwname = 'ts_ext_wrappers_hw'),
         'no hello_world FDW is carried (it blocks platform major upgrades)';
  assert (select fdwhandler::regproc::text || '/' || fdwvalidator::regproc::text
            from pg_foreign_data_wrapper where fdwname = 'ts_ext_wrappers_stripe')
         ~ 'stripe_fdw_handler/.*stripe_fdw_validator$',
         'stripe FDW handler/validator, got '
           || (select fdwhandler::regproc::text || '/' || fdwvalidator::regproc::text
                 from pg_foreign_data_wrapper where fdwname = 'ts_ext_wrappers_stripe');
  assert (select count(*) from pg_foreign_data_wrapper w
            join pg_depend d on d.refclassid = 'pg_extension'::regclass
                            and d.classid = 'pg_proc'::regclass
                            and d.objid in (w.fdwhandler, w.fdwvalidator) and d.deptype = 'e'
            join pg_extension e on e.oid = d.refobjid and e.extname = 'wrappers'
           where w.fdwname = 'ts_ext_wrappers_stripe') = 2,
         'handler and validator of the FDW still belong to extension wrappers';

  -- servers and options (the secret itself is not an option, only its id)
  assert (select array_agg(o order by o) from pg_foreign_server s, unnest(s.srvoptions) o
           where s.srvname = 'ts_ext_wrappers_stripe_srv' and o not like 'api_key_id=%')
         = array['api_url=http://127.0.0.1:1/v1', 'api_version=2024-06-20'],
         'stripe server options, got ' || (select srvoptions::text from pg_foreign_server where srvname = 'ts_ext_wrappers_stripe_srv');
  assert (select count(*) from pg_foreign_server s
            join pg_foreign_data_wrapper w on w.oid = s.srvfdw
           where s.srvowner = 'postgres'::regrole
             and s.srvname = 'ts_ext_wrappers_stripe_srv' and w.fdwname = 'ts_ext_wrappers_stripe') = 1,
         'the server is owned by postgres and attached to its FDW';
  assert (select umoptions from pg_user_mappings
           where srvname = 'ts_ext_wrappers_stripe_srv' and usename = 'postgres')
         = array['user=mapped_user'], 'user mapping options';

  -- the vault reference: resolves to the populated secret
  select o into ref from pg_foreign_server s, unnest(s.srvoptions) o
   where s.srvname = 'ts_ext_wrappers_stripe_srv' and o like 'api_key_id=%';
  assert ref is not null, 'stripe server still has an api_key_id option';
  ref := substr(ref, length('api_key_id=') + 1);
  select extversion into v from pg_extension where extname = 'wrappers';
  assert (select count(*) from vault.secrets
           where name = 'ts_ext_wrappers_key' and (id::text = ref or key_id::text = ref)) = 1,
         'api_key_id ' || ref || ' references the vault secret ts_ext_wrappers_key by id or key_id';
  assert (select decrypted_secret from vault.decrypted_secrets where name = 'ts_ext_wrappers_key') = 'sk_test_continuity_literal',
         'vault secret value was set by populate';
  if string_to_array(v, '.')::int[] >= '{0,5,0}'::int[] then
    assert (select id::text from vault.secrets where name = 'ts_ext_wrappers_key') = ref,
           'wrappers ' || v || ' references the secret by vault.secrets.id, got ' || ref;
  end if;

  -- foreign tables: server, options, columns, column options, comment
  assert (select ftoptions from pg_foreign_table where ftrelid = 'ts_ext_wrappers.stripe_balance'::regclass)
         = array['object=balance'], 'stripe_balance options';
  assert (select ftoptions from pg_foreign_table where ftrelid = 'ts_ext_wrappers.stripe_customers'::regclass)
         = array['object=customers', 'rowid_column=id'], 'stripe_customers options';
  assert (select s.srvname from pg_foreign_table t join pg_foreign_server s on s.oid = t.ftserver
           where t.ftrelid = 'ts_ext_wrappers.stripe_customers'::regclass) = 'ts_ext_wrappers_stripe_srv',
         'stripe_customers server';
  assert (select string_agg(attname || ' ' || format_type(atttypid, atttypmod), ', ' order by attnum)
            from pg_attribute where attrelid = 'ts_ext_wrappers.stripe_customers'::regclass
             and attnum > 0 and not attisdropped)
         = 'id text, email text, name text, created timestamp without time zone, attrs jsonb',
         'stripe_customers columns';
  assert (select string_agg(attname || ' ' || format_type(atttypid, atttypmod), ', ' order by attnum)
            from pg_attribute where attrelid = 'ts_ext_wrappers.stripe_balance'::regclass
             and attnum > 0 and not attisdropped) = 'amount bigint, currency text, attrs jsonb',
         'stripe_balance columns';
  assert (select attfdwoptions from pg_attribute
           where attrelid = 'ts_ext_wrappers.stripe_customers'::regclass and attname = 'email')
         = array['column_name=email_address'], 'column option on stripe_customers.email';
  assert obj_description('ts_ext_wrappers.stripe_customers'::regclass, 'pg_class') = 'ts_ext_wrappers customers',
         'foreign table comment';

  -- grants
  assert has_table_privilege('anon', 'ts_ext_wrappers.stripe_balance', 'select'), 'anon can select stripe_balance';
  assert not has_table_privilege('anon', 'ts_ext_wrappers.stripe_balance', 'insert'),
         'anon cannot insert into stripe_balance';
  assert has_table_privilege('authenticated', 'ts_ext_wrappers.stripe_customers', 'insert'),
         'authenticated can insert into stripe_customers';
  assert not has_table_privilege('anon', 'ts_ext_wrappers.stripe_customers', 'select'),
         'anon has no access to stripe_customers';
  assert has_foreign_data_wrapper_privilege('authenticated', 'ts_ext_wrappers_stripe', 'usage'),
         'authenticated has usage on the stripe FDW';
  assert not has_foreign_data_wrapper_privilege('anon', 'ts_ext_wrappers_stripe', 'usage'),
         'anon has no usage on the stripe FDW';
  assert has_server_privilege('authenticated', 'ts_ext_wrappers_stripe_srv', 'usage'),
         'authenticated has usage on the stripe server';
  assert not has_server_privilege('anon', 'ts_ext_wrappers_stripe_srv', 'usage'),
         'anon has no usage on the stripe server';

  -- vault lookup path: with the stored reference the wrapper resolves the
  -- secret and only then fails reaching the (unreachable) remote; with a
  -- missing secret the failure is in the vault lookup itself (see touch.sql).
  -- (ASSERT_FAILURE is not caught by `when others`.)
  if string_to_array(v, '.')::int[] >= '{0,5,0}'::int[] then
    begin
      perform count(*) from ts_ext_wrappers.stripe_customers;
      assert false, 'selecting stripe_customers must fail: the remote is unreachable';
    exception when others then
      get stacked diagnostics msg = message_text;
      assert msg not ilike '%vault%',
             'the stored vault reference resolved, but the error was: ' || msg;
    end;
  end if;
end $$;

commit;

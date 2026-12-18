-- ext_wrappers exercise: self-contained, point-in-time use of the framework
-- using objects of its own (names carry the backend pid, so it is safe to run
-- concurrently); uses nothing from setup/populate. Rolled back.
-- Covers: creating an FDW from the extension's handler/validator as postgres,
-- the hello_world data path (row content, id column, rejected insert, server
-- options), option validation, and the vault secret lookup. hello_world lives
-- only here (inside the rolled-back transaction): the platform refuses major
-- upgrades while any FDW uses it, so setup.sql never creates one.
-- Not covered (needs external services): real remote data fetches.
begin;
select 'tsx_ext_wrappers_' || pg_backend_pid() as sch,
       'tsx_ext_wrappers_' || pg_backend_pid() || '_s' as ssrv \gset
select set_config('search_path', :'sch' || ', extensions, public', true);
create schema :"sch";

create foreign data wrapper :"sch"
  handler hello_world_fdw_handler validator hello_world_fdw_validator;
create server :"sch" foreign data wrapper :"sch" options (a '1');
create foreign table :"sch".hw (id bigint, col text) server :"sch";

create foreign data wrapper :"ssrv"
  handler stripe_fdw_handler validator stripe_fdw_validator;
create server :"ssrv" foreign data wrapper :"ssrv"
  options (api_url 'http://127.0.0.1:1/v1');

do $$
declare
  v text;
  msg text;
  sid uuid;
  w text;
begin
  w := current_schema();
  select extversion into v from pg_extension where extname = 'wrappers';

  -- the FDW built by postgres from the extension's functions serves rows
  assert (select count(*) from pg_foreign_data_wrapper where fdwname = w and fdwowner = 'postgres'::regrole) = 1,
         'FDW ' || w || ' created and owned by postgres';
  assert (select count(*) from hw) = 1, 'hello_world foreign table returns one row';
  assert (select col from hw) = 'Hello world', 'hello_world row content';
  assert (select id from hw) is not null, 'hello_world id column is returned';
  execute format('alter server %I options (set a %L, add b %L)', w, '2', '3');
  assert (select srvoptions from pg_foreign_server where srvname = w) = array['a=2', 'b=3'], 'server options altered';
  assert (select count(*) from hw) = 1, 'foreign table still served after the server options change';
  -- a modifying statement reaches the wrapper and is rejected cleanly (the
  -- table has no rowid_column), not with a crash
  begin
    insert into hw values (1, 'x');
    assert false, 'insert through a hello_world foreign table without rowid_column must fail';
  exception when others then
    get stacked diagnostics msg = message_text;
    assert msg not like 'insert through%', msg;
  end;

  -- stripe validator: a foreign table must name its object
  begin
    execute format('create foreign table %I.bad (id text) server %I', w, w || '_s');
    assert false, 'creating a stripe foreign table without option object must fail';
  exception when others then
    get stacked diagnostics msg = message_text;
    assert msg ilike '%object%', 'validator error must name the missing option object, got: ' || msg;
  end;
  execute format('create foreign table %I.customers (id text, email text) server %I options (object %L)',
                 w, w || '_s', 'customers');
  assert (select ftoptions from pg_foreign_table where ftrelid = (w || '.customers')::regclass)
         = array['object=customers'], 'stripe foreign table options';

  -- vault secret lookup (wrappers >= 0.5.0 references vault.secrets.id)
  if string_to_array(v, '.')::int[] >= '{0,5,0}'::int[] then
    sid := vault.create_secret('sk_test_exercise_literal', w || '_key');
    execute format('alter server %I options (add api_key_id %L)', w || '_s', sid);
    begin
      execute format('select count(*) from %I.customers', w);
      assert false, 'selecting the stripe table must fail: the remote is unreachable';
    exception when others then
      get stacked diagnostics msg = message_text;
      assert msg not ilike '%vault%', 'an existing vault secret must resolve, but the error was: ' || msg;
    end;
    execute format('alter server %I options (set api_key_id %L)', w || '_s', '00000000-0000-0000-0000-000000000000');
    begin
      execute format('select count(*) from %I.customers', w);
      assert false, 'selecting the stripe table must fail: the secret is missing';
    exception when others then
      get stacked diagnostics msg = message_text;
      assert msg ilike '%vault%', 'a missing vault secret must fail in the vault lookup, got: ' || msg;
    end;
  end if;
end $$;
rollback;

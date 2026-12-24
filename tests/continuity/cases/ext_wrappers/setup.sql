-- ext_wrappers setup: Supabase Wrappers (the FDW framework) in `extensions`,
-- then, as postgres, foreign data wrappers built from the extension's own
-- handler/validator functions, a foreign server, a user mapping, foreign tables
-- and grants. All DDL, except the vault secret row. Only the stripe wrapper is
-- used here: catalog state and option handling only (returning data needs a
-- network); its server references a vault secret by id.
-- hello_world (the extension's demo wrapper, a real data path with one fixed
-- row) is deliberately exercise-only: the Supabase platform refuses a major
-- version upgrade while any FDW uses hello_world_fdw_handler, so a customer
-- can never carry that state across one. exercise.sql covers it instead.
-- The secret row is created here (with a placeholder value, only if absent) so
-- that the server option, which is DDL, can reference it; populate.sql then
-- sets the secret's value. Wrappers up to 0.4.5 referenced the secret's key_id;
-- later versions reference vault.secrets.id (the upgrade tooling rewrites the
-- option when moving to pgsodium-less Vault), so the reference is created in
-- the form the installed version expects. supabase_vault is already installed
-- by the platform, so it is not created here.
-- Foreign data wrappers and servers are database-global, hence the ts_ prefix.
create schema if not exists extensions;
create extension if not exists wrappers with schema extensions;

set search_path = ts_ext_wrappers, extensions, public;

select vault.create_secret('placeholder', 'ts_ext_wrappers_key', 'continuity: wrappers server credential')
 where not exists (select 1 from vault.secrets where name = 'ts_ext_wrappers_key');
select case
         when string_to_array(e.extversion, '.')::int[] <= '{0,4,5}'::int[]
              and s.key_id is not null then s.key_id::text
         else s.id::text
       end as ref
  from pg_extension e, vault.secrets s
 where e.extname = 'wrappers' and s.name = 'ts_ext_wrappers_key' \gset

create schema ts_ext_wrappers;

create foreign data wrapper ts_ext_wrappers_stripe
  handler stripe_fdw_handler
  validator stripe_fdw_validator;

create server ts_ext_wrappers_stripe_srv
  foreign data wrapper ts_ext_wrappers_stripe
  options (api_url 'http://127.0.0.1:1/v1', api_version '2024-06-20', api_key_id :'ref');

create user mapping for postgres server ts_ext_wrappers_stripe_srv
  options (user 'mapped_user');

create foreign table ts_ext_wrappers.stripe_customers (
  id      text,
  email   text,
  name    text,
  created timestamp,
  attrs   jsonb
) server ts_ext_wrappers_stripe_srv
  options (object 'customers', rowid_column 'id');
alter foreign table ts_ext_wrappers.stripe_customers
  alter column email options (add column_name 'email_address');
comment on foreign table ts_ext_wrappers.stripe_customers is 'ts_ext_wrappers customers';

-- a second table, readable by anon (stripe_customers is not)
create foreign table ts_ext_wrappers.stripe_balance (
  amount   bigint,
  currency text,
  attrs    jsonb
) server ts_ext_wrappers_stripe_srv options (object 'balance');

grant usage on schema ts_ext_wrappers to anon, authenticated;
grant usage on foreign data wrapper ts_ext_wrappers_stripe to authenticated;
grant usage on foreign server ts_ext_wrappers_stripe_srv to authenticated;
grant select on ts_ext_wrappers.stripe_balance to anon, authenticated;
grant select, insert on ts_ext_wrappers.stripe_customers to authenticated;

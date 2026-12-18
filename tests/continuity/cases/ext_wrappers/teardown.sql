-- ext_wrappers teardown: removes the foreign data wrappers (cascading to
-- their servers, user mappings and foreign tables), the case schema and the
-- vault secret. The hw FDW is no longer created; it is dropped in case state
-- from an older version of this case is present. Never drops the extension. Safe to run twice.
drop schema if exists ts_ext_wrappers cascade;
drop foreign data wrapper if exists ts_ext_wrappers_hw cascade;
drop foreign data wrapper if exists ts_ext_wrappers_stripe cascade;
select to_regclass('vault.secrets') is not null as has_vault \gset
\if :has_vault
  delete from vault.secrets where name = 'ts_ext_wrappers_key';
\endif

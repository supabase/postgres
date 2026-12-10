-- ext_wrappers populate: rows only. The vault secret (a row, referenced from the
-- stripe server's api_key_id option so the credential is not stored in the
-- server) was created by setup.sql with a placeholder; this sets its value.
select vault.update_secret(id, 'sk_test_continuity_literal', 'ts_ext_wrappers_key',
                           'continuity: wrappers server credential') is null as upd
  from vault.secrets where name = 'ts_ext_wrappers_key';

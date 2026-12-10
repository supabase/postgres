-- ext_supabase_vault populate: three secrets, created through the public API only.
select vault.create_secret('correct horse battery staple', 'ts_ext_supabase_vault_plain', 'plain ascii secret');
select vault.create_secret('pässwörd 🔑 日本語 ✓', 'ts_ext_supabase_vault_unicode', 'unicode secret ✓');
select vault.create_secret(repeat('0123456789abcdef', 512), 'ts_ext_supabase_vault_long', 'long secret, 8192 chars');

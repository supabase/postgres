BEGIN;
set local role postgres;
create extension pgtap with schema extensions;
reset role;

SELECT plan(6);

-- supautils is loaded at session start via session_preload_libraries
SELECT ok(
  current_setting('session_preload_libraries') ~ '\msupautils\M',
  'supautils is in session_preload_libraries'
);

-- so its settings exist and are populated from supautils.conf
SELECT ok(
  coalesce(current_setting('supautils.privileged_extensions', true), '') <> '',
  'supautils.privileged_extensions is set and non-empty'
);

-- spot-check a few stable entries rather than the whole list
SELECT ok(
  string_to_array(replace(current_setting('supautils.privileged_extensions', true), ' ', ''), ',')
    @> ARRAY['pg_cron']::text[],
  'pg_cron is a privileged extension'
);

SELECT ok(
  string_to_array(replace(current_setting('supautils.privileged_extensions', true), ' ', ''), ',')
    @> ARRAY['pgsodium']::text[],
  'pgsodium is a privileged extension'
);

SELECT ok(
  string_to_array(replace(current_setting('supautils.privileged_extensions', true), ' ', ''), ',')
    @> ARRAY['vector']::text[],
  'vector is a privileged extension'
);

-- postgres must not be able to drop orioledb (only installed in orioledb-17)
SET LOCAL ROLE postgres;
SELECT CASE
  WHEN EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'orioledb')
    THEN throws_ok('DROP EXTENSION orioledb', '42501', NULL, 'postgres cannot drop orioledb')
  ELSE skip('orioledb is not installed in this variant', 1)
END;
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;

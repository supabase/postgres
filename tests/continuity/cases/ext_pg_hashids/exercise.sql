-- ext_pg_hashids exercise: hashids encode/decode round trips and known answers.
-- Self-contained; rolled back; safe to run concurrently (schema name carries the backend pid).
-- Install the extension only when absent (fresh published images do not ship it).
-- Concurrent copies may race on the catalog insert; the loser's error is ignored.
select not exists (select 1 from pg_extension where extname = 'pg_hashids') as need \gset
\if :need
do $$
begin
  create extension if not exists pg_hashids schema extensions;
exception when duplicate_object or unique_violation then null;
end $$;
\endif


begin;
select 'tsx_ext_pg_hashids_' || pg_backend_pid() as sch \gset
create schema :"sch";
select set_config('search_path', :'sch' || ', extensions, public', true);

do $$
declare
  e text;
begin
  e := id_encode(1234567);
  assert id_decode(e) = array[1234567]::bigint[], 'round trip without salt, got ' || e;
  e := id_encode(1234567, 'my salt');
  assert id_decode(e, 'my salt') = array[1234567]::bigint[], 'round trip with salt, got ' || e;
  assert id_encode(1234567, 'my salt') = e, 'encoding is deterministic';
  assert id_encode(1234567, 'other salt') <> e, 'different salt gives a different hash';
  e := id_encode(1234567, 'my salt', 12);
  assert length(e) >= 12, 'min length honored, got ' || e;
  assert id_decode(e, 'my salt', 12) = array[1234567]::bigint[], 'round trip with min length';
  e := id_encode(array[1, 2, 3]::bigint[], 'my salt');
  assert id_decode(e, 'my salt') = array[1, 2, 3]::bigint[], 'array round trip, got ' || e;
  assert id_decode_once(id_encode(42, 's'), 's') = 42, 'id_decode_once';
  assert id_encode(0) is not null and id_decode(id_encode(0)) = array[0]::bigint[], 'zero round trip';
  -- known answers from the Hashids reference implementation, salt "this is my salt"
  assert id_encode(12345, 'this is my salt') = 'NkK9', 'known answer for 12345, got ' || id_encode(12345, 'this is my salt');
  assert id_encode(array[683, 94108, 123, 5]::bigint[], 'this is my salt') = 'aBMswoO2UB3Sj', 'known answer for [683,94108,123,5], got ' || id_encode(array[683, 94108, 123, 5]::bigint[], 'this is my salt');
end $$;
rollback;

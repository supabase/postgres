-- core_database_defaults exercise: encoding, default collation locale, and
-- behavior that depends on the database's collation provider. Read-only,
-- stateless. Behavior follows the database's own provider, not the server
-- major: a 15 project upgraded to 17 keeps libc. The image's default provider
-- is checked in populate.sql, and verify.sql checks that a transition kept it.
-- data_checksums is deliberately not asserted: docker images ship it off,
-- the ansible-built AMI turns it on.
select datlocprovider = 'i' as icu from pg_database where datname = current_database() \gset

do $$
declare
  d record;
begin
  assert current_setting('server_encoding') = 'UTF8', 'server_encoding must be UTF8';
  for d in select datname, datcollate, datctype, encoding, datlocprovider from pg_database
            where datname in (current_database(), 'template1') loop
    assert pg_encoding_to_char(d.encoding) = 'UTF8', format('%s encoding is %s', d.datname, pg_encoding_to_char(d.encoding));
    assert d.datcollate = 'en_US.UTF-8' and d.datctype = 'en_US.UTF-8',
           format('%s collate/ctype are %s/%s, expected en_US.UTF-8', d.datname, d.datcollate, d.datctype);
  end loop;
end $$;

-- behavior of the default collation: linguistic, not byte order (C would give 1,A,B,Z,a,b,e,é)
do $$
declare
  got text[];
begin
  -- macOS libc has no linguistic collation for UTF-8 locales (byte order), so a Darwin build
  -- (a local nix check) cannot show this; every Linux build and the published images do
  if version() like '%darwin%' then
    raise notice 'continuity: core_database_defaults skipped: linguistic collation checks (Darwin build)';
  else
    select array_agg(x order by x) into got from unnest(array['b', 'B', 'a', 'A', '1', 'Z', 'é', 'e']) as x;
    assert got = array['1', 'a', 'A', 'b', 'B', 'e', 'é', 'Z'], format('default collation sort order: %s', got);
    assert 'a' < 'B' and 'B' < 'c' and 'e' < 'é' and 'é' < 'f', 'default collation compares linguistically';
  end if;
  assert 'É' ilike 'é', 'ILIKE folds non-ASCII case';
  assert upper('é') = 'É' and lower('É') = 'é', 'upper/lower handle non-ASCII';
end $$;

-- provider-specific: ICU case mapping expands the sharp s, glibc leaves it alone
\if :icu
do $$
begin
  assert upper('straße') = 'STRASSE', format('ICU upper(straße) = %s', upper('straße'));
end $$;
\else
do $$
begin
  assert upper('straße') = 'STRAßE', format('libc upper(straße) = %s', upper('straße'));
end $$;
\endif

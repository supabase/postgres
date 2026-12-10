-- core_database_defaults exercise: encoding, default collation provider/locale,
-- and behavior that depends on them. Read-only, stateless.
--
-- Source of truth is the PUBLISHED docker images, not the ansible initdb args:
--   PG17 image: ICU provider ('i'), locale en-US, datcollate/datctype en_US.UTF-8
--   PG15 image: libc provider ('c'), en_US.UTF-8
-- A build that uses libc on PG17 (suspected for the supabox image) is EXPECTED
-- to fail the provider assertion here; that is the point of the case.
-- data_checksums is deliberately not asserted: docker images ship it off,
-- the ansible-built AMI turns it on.
select current_setting('server_version_num')::int >= 170000 as is17 \gset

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

\if :is17
do $$
begin
  assert (select datlocprovider from pg_database where datname = current_database()) = 'i',
         'PG17 default collation provider must be icu (i)';
  assert (select to_jsonb(d) ->> 'datlocale' from pg_database d where datname = current_database()) in ('en-US', 'en_US.UTF-8'),
         'PG17 ICU locale must be en-US';
end $$;
\else
do $$
begin
  assert (select datlocprovider from pg_database where datname = current_database()) = 'c',
         'PG15 default collation provider must be libc (c)';
end $$;
\endif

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
\if :is17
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

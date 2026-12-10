-- core_database_defaults populate: record the database's collation settings
-- as created on this image. pg_upgrade carries them over
-- unchanged (a 15 project stays libc on 17, even though a new 17 project is
-- ICU), so verify.sql checks that they are what they were here.
-- on conflict do nothing keeps the original snapshot on re-run.
insert into ts_core_database_defaults.snap (datname, datlocprovider, datcollate, datctype, datlocale)
select d.datname, d.datlocprovider, d.datcollate, d.datctype,
       coalesce(to_jsonb(d) ->> 'datlocale', to_jsonb(d) ->> 'daticulocale')
  from pg_database d
 where d.datname = current_database()
on conflict (datname) do nothing;

-- The image's own defaults, checked here because populate runs on a freshly
-- created database (after an upgrade the old image's settings remain, and
-- pg_upgrade copies template0's too, so nothing later can see them).
-- Source of truth is the PUBLISHED images, not the ansible initdb args:
--   PG17 image: ICU provider ('i'), locale en-US, datcollate/datctype en_US.UTF-8
--   PG15 image: libc provider ('c'), en_US.UTF-8
-- A build that uses libc on PG17 (suspected for the supabox image) is EXPECTED
-- to fail here; that is the point.
select current_setting('server_version_num')::int >= 170000 as is17 \gset
\if :is17
do $$
begin
  assert (select datlocprovider from pg_database where datname = current_database()) = 'i',
         'PG17 image default collation provider must be icu (i)';
  assert (select to_jsonb(d) ->> 'datlocale' from pg_database d where datname = current_database()) in ('en-US', 'en_US.UTF-8'),
         'PG17 image ICU locale must be en-US';
end $$;
\else
do $$
begin
  assert (select datlocprovider from pg_database where datname = current_database()) = 'c',
         'PG15 image default collation provider must be libc (c)';
end $$;
\endif

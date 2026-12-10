-- core_database_defaults verify: read-only. The database's collation settings
-- are still the ones populate recorded: an upgrade must not change the provider
-- or locale under existing text indexes.
begin transaction read only;

do $$
declare
  s record;
  d record;
begin
  select * into s from ts_core_database_defaults.snap where datname = current_database();
  assert found, 'no snapshot for this database (populate did not run)';
  select datlocprovider, datcollate, datctype,
         coalesce(to_jsonb(x) ->> 'datlocale', to_jsonb(x) ->> 'daticulocale') as datlocale
    into d from pg_database x where datname = current_database();
  assert d.datlocprovider = s.datlocprovider,
         format('collation provider changed from %s to %s', s.datlocprovider, d.datlocprovider);
  assert d.datcollate = s.datcollate and d.datctype = s.datctype,
         format('collate/ctype changed from %s/%s to %s/%s', s.datcollate, s.datctype, d.datcollate, d.datctype);
  assert d.datlocale is not distinct from s.datlocale,
         format('locale changed from %s to %s', s.datlocale, d.datlocale);
end $$;

commit;

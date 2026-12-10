-- ext_address_standardizer exercise (exercise only: the extension is a pure
-- parser driven by the us_lex/us_gaz/us_rules tables that
-- address_standardizer_data_us ships, and this case does not modify those
-- shared tables). Read-only; safe to run concurrently.
create schema if not exists extensions;
create extension if not exists address_standardizer with schema extensions;
create extension if not exists address_standardizer_data_us with schema extensions;

set search_path = extensions, public;

do $$
declare
  r record;
begin
  -- the data tables are populated and postgres can read them
  assert (select count(*) from us_lex) > 1000, 'us_lex is populated';
  assert (select count(*) from us_gaz) > 500, 'us_gaz is populated';
  assert (select count(*) from us_rules) > 1000, 'us_rules is populated';
  assert has_table_privilege('us_lex', 'select') and has_table_privilege('us_gaz', 'select') and has_table_privilege('us_rules', 'select'),
         'postgres can read the data tables';

  -- single-line input
  select * into r from standardize_address('us_lex', 'us_gaz', 'us_rules', '123 Main Street, Springfield, IL 62701');
  assert r.house_num = '123' and r.name = 'MAIN' and r.suftype = 'STREET' and r.city = 'SPRINGFIELD' and r.state = 'ILLINOIS' and r.postcode = '62701',
         format('single-line standardization, got %s', r);

  -- two-line input (street / city-state-zip), with a unit
  select * into r from standardize_address('us_lex', 'us_gaz', 'us_rules', '1 Devonshire Place', 'Boston, MA 02109');
  assert r.house_num = '1' and r.name = 'DEVONSHIRE' and r.suftype = 'PLACE' and r.city = 'BOSTON' and r.state = 'MASSACHUSETTS' and r.postcode = '02109',
         format('micro/macro standardization, got %s', r);
  select * into r from standardize_address('us_lex', 'us_gaz', 'us_rules', '400 N Broad St Apt 12', 'Philadelphia, PA 19130');
  assert r.house_num like '400%' and r.name = 'BROAD' and r.suftype = 'STREET' and r.city = 'PHILADELPHIA' and r.state = 'PENNSYLVANIA',
         format('suffix expansion and state-name expansion, got %s', r);
  assert r.unit is not null and r.unit like '%12%', format('unit captured, got %s', r.unit);

  -- the row shape is the stdaddr composite type
  assert (select count(*) from pg_attribute where attrelid = (select typrelid from pg_type where oid = 'stdaddr'::regtype) and attnum > 0) = 16, 'stdaddr has 16 attributes';

  -- parse_address is a table-free parser
  select * into r from parse_address('1 Devonshire Place, Boston, MA 02109');
  assert r.num = '1' and r.street = 'Devonshire Place' and r.city = 'Boston' and r.state = 'MA' and r.zip = '02109',
         format('parse_address, got %s', r);

  -- usable in set-based SQL
  assert (select string_agg((s).house_num || ':' || (s).name, ',' order by i)
            from (select i, standardize_address('us_lex', 'us_gaz', 'us_rules', a, 'Austin, TX 78701') s
                    from unnest(array['10 Congress Avenue', '20 Lamar Blvd']) with ordinality as t (a, i)) q) = '10:CONGRESS,20:LAMAR',
         'standardize_address inside a query';
end $$;

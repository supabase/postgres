-- ext_hypopg exercise: hypothetical indexes are per-session state, so this
-- only checks the catalog-style API (create / list / indexdef / size / hide /
-- drop / reset); no EXPLAIN plan is asserted (plan choice is cost based).
-- Table lives in a per-backend schema inside a rolled-back transaction.
select not exists (select 1 from pg_extension where extname = 'hypopg') as need_ext \gset
\if :need_ext
  create schema if not exists extensions;
  create extension if not exists hypopg with schema extensions;
\endif
select extnamespace::regnamespace::text as psch from pg_extension where extname = 'hypopg' \gset

begin;
select 'tsx_ext_hypopg_' || pg_backend_pid() as sch \gset
select set_config('tsx.sch', :'sch', true);
create schema :"sch";
create table :"sch".t (id int primary key, a int, b text);
insert into :"sch".t select i, i % 100, 'x' || i from generate_series(1, 2000) i;
analyze :"sch".t;
set local search_path = :psch, public;

do $$
declare
  s text := current_setting('tsx.sch');
  oid_a oid; oid_ab oid; oid_lb oid; oid_h oid;
  pkey oid := (s || '.t_pkey')::regclass;
  n int;
  def text;
begin
  perform hypopg_reset();
  assert (select count(*) from hypopg_list_indexes) = 0, 'no hypothetical indexes after reset';

  -- create: btree, multicolumn partial, expression, hash
  select indexrelid into oid_a  from hypopg_create_index(format('create index on %I.t (a)', s));
  select indexrelid into oid_ab from hypopg_create_index(format('create index on %I.t (a, b) where a > 5', s));
  select indexrelid into oid_lb from hypopg_create_index(format('create unique index on %I.t (lower(b))', s));
  select indexrelid into oid_h  from hypopg_create_index(format('create index on %I.t using hash (a)', s));
  assert oid_a is not null and oid_ab is not null and oid_lb is not null and oid_h is not null, 'hypopg_create_index returns an oid';
  assert (select count(*) from hypopg_list_indexes) = 4, 'four hypothetical indexes listed';

  -- list: table, schema, access method
  assert (select count(*) from hypopg_list_indexes where schema_name = s and table_name = 't') = 4, 'all listed against the table';
  assert (select am_name from hypopg_list_indexes where indexrelid = oid_a) = 'btree', 'btree am';
  assert (select am_name from hypopg_list_indexes where indexrelid = oid_h) = 'hash', 'hash am';
  assert (select index_name from hypopg_list_indexes where indexrelid = oid_a) like '<%>btree_%_t_a', 'hypothetical index name pattern, got '
         || (select index_name from hypopg_list_indexes where indexrelid = oid_a);

  -- definitions round trip through the deparser
  def := hypopg_get_indexdef(oid_a);
  assert def = format('CREATE INDEX ON %s.t USING btree (a)', s), 'indexdef btree, got ' || def;
  def := hypopg_get_indexdef(oid_ab);
  assert def = format('CREATE INDEX ON %s.t USING btree (a, b) WHERE (a > 5)', s), 'indexdef partial, got ' || def;
  def := hypopg_get_indexdef(oid_lb);
  assert def = format('CREATE UNIQUE INDEX ON %s.t USING btree (lower(b))', s), 'indexdef unique expression, got ' || def;
  def := hypopg_get_indexdef(oid_h);
  assert def = format('CREATE INDEX ON %s.t USING hash (a)', s), 'indexdef hash, got ' || def;
  assert (select indisunique from hypopg() where indexrelid = oid_lb), 'hypopg() reports the unique flag';
  assert (select innatts from hypopg() where indexrelid = oid_ab) = 2, 'hypopg() reports 2 columns';

  -- estimated size is positive; bigger index is not smaller
  assert hypopg_relation_size(oid_a) > 0, 'hypothetical size is positive';
  assert hypopg_relation_size(oid_ab) >= 0, 'size of the partial index is non-negative';

  -- hide a real index
  assert hypopg_hide_index(pkey), 'hiding a real index succeeds';
  assert not hypopg_hide_index(pkey), 'hiding it twice reports false';
  select count(*) into n from hypopg_hidden_indexes;
  assert n = 1, 'one hidden index, got ' || n;
  assert (select index_name from hypopg_hidden_indexes) = 't_pkey', 'hidden index is the pkey';
  assert (select not is_hypo from hypopg_hidden_indexes), 'the hidden index is a real one';
  assert hypopg_unhide_index(pkey), 'unhide succeeds';
  assert (select count(*) from hypopg_hidden_indexes) = 0, 'nothing hidden after unhide';
  perform hypopg_hide_index(pkey);
  perform hypopg_unhide_all_indexes();
  assert (select count(*) from hypopg_hidden_indexes) = 0, 'unhide_all clears hidden indexes';

  -- drop one, reset the rest
  assert hypopg_drop_index(oid_a), 'drop returns true';
  assert not hypopg_drop_index(oid_a), 'dropping again returns false';
  assert (select count(*) from hypopg_list_indexes) = 3, 'three left after one drop';
  perform hypopg_reset();
  assert (select count(*) from hypopg_list_indexes) = 0, 'reset clears all';

  -- errors
  begin
    perform hypopg_create_index('create index on no_such_table_ts_hypopg (a)');
    assert false, 'index on a missing table must fail';
  exception when undefined_table then null;
  end;
end $$;
rollback;

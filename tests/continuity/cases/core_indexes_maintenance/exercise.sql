-- core_indexes_maintenance exercise: online index builds and rebuilds on a
-- run-scoped table (names carry the backend pid). CREATE INDEX CONCURRENTLY and
-- REINDEX CONCURRENTLY cannot run in a transaction block, so this file uses
-- plain autocommit statements. Everything is dropped at the end.
select 'tsx_core_indexes_maintenance_' || pg_backend_pid() as s \gset
select set_config('tsx.s', :'s', false) \gset

create schema :"s";
create table :"s".t (id int primary key, email text not null, grp int not null, body text);
insert into :"s".t
select i, 'Mail' || i || '@x.test', i % 7,
       case when i % 25 = 0 then (select string_agg(md5(i || '-' || j), '') from generate_series(1, 200) j) end
from generate_series(1, 500) s (i);

create temp table base as
select count(*) as n, sum(grp) as g, count(*) filter (where grp = 3) as g3 from :"s".t;

-- online builds (plain statements)
create unique index concurrently t_email_lower_key on :"s".t (lower(email));
create index concurrently t_grp3_idx on :"s".t (id) where grp = 3;
create index concurrently t_grp_idx on :"s".t (grp) include (id) with (fillfactor = 60);

-- a unique build over duplicates fails midway and leaves an INVALID index behind
\set ON_ERROR_STOP off
create unique index concurrently t_grp_unique on :"s".t (grp);
\set ON_ERROR_STOP on

do $$
declare
  s text := current_setting('tsx.s');
  n bigint;
begin
  assert (select count(*) from pg_index i join pg_class c on c.oid = i.indrelid
          where c.relnamespace = s::regnamespace and i.indisvalid) = 4, 'expected 4 valid indexes (pk + 3 built concurrently)';
  assert (select not indisvalid from pg_index where indexrelid = (quote_ident(s) || '.t_grp_unique')::regclass),
    'failed CREATE UNIQUE INDEX CONCURRENTLY should leave an invalid index';
  execute format('drop index %I.t_grp_unique', s);

  -- results identical with and without index use
  perform set_config('enable_seqscan', 'off', true);
  execute format('select count(*) from %I.t where grp = 3', s) into n;
  assert n = (select g3 from base), 'partial/covering index count ' || n || ', expected ' || (select g3 from base);
  execute format('select id from %I.t where lower(email) = %L', s, 'mail42@x.test') into n;
  assert n = 42, 'expression index lookup returned ' || coalesce(n::text, 'NULL');
  perform set_config('enable_seqscan', 'on', true);

  -- uniqueness is enforced by the concurrently built index
  begin
    execute format('insert into %I.t values (1000, %L, 0, null)', s, 'MAIL1@X.TEST');
    raise exception 'duplicate lower(email) accepted';
  exception when unique_violation then null;
  end;
end $$;

-- online rebuilds
reindex index concurrently :"s".t_email_lower_key;
reindex index concurrently :"s".t_grp_idx;
reindex table concurrently :"s".t;
vacuum :"s".t;

do $$
declare
  s text := current_setting('tsx.s');
  n bigint; g bigint;
begin
  assert not exists (select 1 from pg_index i join pg_class c on c.oid = i.indrelid
                     where c.relnamespace = s::regnamespace and not (i.indisvalid and i.indisready)),
    'invalid index remains after REINDEX CONCURRENTLY';
  perform set_config('enable_seqscan', 'off', true);
  execute format('select count(*), sum(grp) from %I.t', s) into n, g;
  assert n = (select base.n from base) and g = (select base.g from base), format('data changed by rebuild: (%s, %s)', n, g);
  execute format('select count(*) from %I.t where grp = 3', s) into n;
  assert n = (select g3 from base), 'after rebuild grp=3 count ' || n;
  begin
    execute format('insert into %I.t values (1000, %L, 0, null)', s, 'mail2@X.TEST');
    raise exception 'uniqueness lost after rebuild';
  exception when unique_violation then null;
  end;
  perform set_config('enable_seqscan', 'on', true);

  -- toast and blocking (transactional) reindex, fillfactor change
  execute format('reindex table %I.t', s);
  execute format('select count(*) from %I.t where body is not null and length(body) = 6400', s) into n;
  assert n = 20, 'toasted rows after REINDEX TABLE: ' || n;
  execute format('alter index %I.t_grp_idx set (fillfactor = 85)', s);
  assert (select reloptions from pg_class where oid = (quote_ident(s) || '.t_grp_idx')::regclass) = array['fillfactor=85'], 'fillfactor not changed';
  execute format('alter index %I.t_grp_idx reset (fillfactor)', s);
  assert (select reloptions from pg_class where oid = (quote_ident(s) || '.t_grp_idx')::regclass) is null, 'fillfactor not reset';
end $$;

drop schema :"s" cascade;

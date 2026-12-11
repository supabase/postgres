-- core_toast_large_values exercise: self-contained. Round-trips values around
-- the in-line/out-of-line (~2 kB) boundary and at 100 kB..2 MB through
-- text/bytea/jsonb, storage/compression ALTERs (a table rewrite is NOT
-- implied, existing datums keep their method), and index limits.
-- Private table, rolled back.
begin;
do $$
declare
  t text := 'tsx_core_toast_large_values_' || pg_backend_pid();
  n bigint;
  bad int[];
  r record;
  lz4 boolean := true;
begin
  execute format('create table %I (id int primary key, s text, b bytea, j jsonb, x text)', t);
  execute format('alter table %I alter column x set storage external', t);

  -- sizes around the toast threshold, incompressible content (md5 hex): length and md5 round-trip
  execute format($i$insert into %I (id, s, b, j, x)
    select len, left(src, len), decode(left(src, len - len %% 2), 'hex'),
           jsonb_build_object('v', left(src, len)), left(src, len)
      from (select len, (select string_agg(md5(i::text), '') from generate_series(1, 70000) i) as src
              from unnest(array[1, 100, 1990, 2000, 2040, 2048, 2100, 2700, 4000, 8000, 8200, 20000, 100000, 500000, 2000000]) len) q$i$, t);
  execute format($i$select array_agg(id order by id) from %I where length(s) <> id or length(x) <> id or md5(s) <> md5(x)
                         or octet_length(b) <> (id - id %% 2) / 2 or length(j ->> 'v') <> id or (j ->> 'v') <> s$i$, t) into bad;
  assert bad is null, 'values that failed the length/md5 round trip: ' || bad::text;
  execute format($i$select md5(s) from %I where id = 2000000$i$, t) into r;
  assert r.md5 = md5(left((select string_agg(md5(i::text), '') from generate_series(1, 70000) i), 2000000)), '2 MB md5';
  -- known md5 of a literal 100 kB repeat
  execute format($i$insert into %I (id, s) values (-1, repeat('abc', 33334))$i$, t);
  execute format($i$select md5(s), length(s) from %I where id = -1$i$, t) into r;
  assert r.md5 = md5(repeat('abc', 33334)) and r.length = 100002, '100 kB repeat';

  -- a rewrite by UPDATE keeps content; compressible values shrink, external ones do not
  execute format($i$update %I set s = repeat('z', 1000000), x = repeat('z', 1000000), b = decode(repeat('7a', 1000000), 'hex') where id = 4000$i$, t);
  execute format($i$select pg_column_size(s) < 100000 as comp, pg_column_size(x) >= 1000000 as ext_full, pg_column_compression(x) is null as ext_raw,
                           pg_column_size(b) < 100000 as bcomp, md5(s) = md5(x) as same from %I where id = 4000$i$, t) into r;
  assert r.comp, 'compressible 1 MB text is stored compressed';
  assert r.ext_full and r.ext_raw, 'external 1 MB text is stored uncompressed';
  assert r.bcomp, 'compressible 1 MB bytea is stored compressed';
  assert r.same, 'compressed and external copies compare equal';

  -- column compression: ALTER affects new datums only
  execute format('alter table %I alter column s set compression pglz', t);
  execute format($i$update %I set s = repeat('q', 500000) where id = 8000$i$, t);
  execute format($i$select pg_column_compression(s) as m from %I where id = 8000$i$, t) into r;
  assert r.m = 'pglz', 'pglz datum, got ' || coalesce(r.m, 'null');
  begin
    execute format('alter table %I alter column s set compression lz4', t);
  exception when feature_not_supported then lz4 := false;
  end;
  if lz4 then
    execute format($i$update %I set s = repeat('r', 500000) where id = 20000$i$, t);
    execute format($i$select pg_column_compression(s) as m, (select pg_column_compression(s) from %I where id = 8000) as old from %I where id = 20000$i$, t, t) into r;
    assert r.m = 'lz4', 'new datum is lz4, got ' || coalesce(r.m, 'null');
    assert r.old = 'pglz', 'old datum keeps pglz after the column switched to lz4, got ' || coalesce(r.old, 'null');
    execute format($i$select md5(s) from %I where id = 20000$i$, t) into r;
    assert r.md5 = md5(repeat('r', 500000)), 'lz4 round trip';
    -- an insert-select copy recompresses with the target's method, content unchanged
    execute format($i$update %I set s = (select s from %I where id = 8000) where id = 100000$i$, t, t);
    execute format($i$select md5(s) as m5 from %I where id = 100000$i$, t) into r;
    assert r.m5 = md5(repeat('q', 500000)), 'content copied from a pglz datum into an lz4 column';
  end if;

  -- storage ALTER: plain forbids big values
  execute format('create table %I (v text)', t || '_p');
  execute format('alter table %I alter column v set storage plain', t || '_p');
  begin
    execute format($i$insert into %I values (repeat('p', 9000))$i$, t || '_p');
    assert false, 'a 9 kB value in a plain column must be refused';
  exception when program_limit_exceeded then null;
  end;
  execute format($i$insert into %I values (repeat('p', 4000))$i$, t || '_p');
  execute format('alter table %I alter column v set storage external', t || '_p');
  execute format($i$insert into %I values (repeat('p', 90000))$i$, t || '_p');
  execute format('select count(*) from %I where length(v) in (4000, 90000)', t || '_p') into n;
  assert n = 2, 'both values readable after switching plain -> external, got ' || n;

  -- indexes over large values
  begin
    execute format($i$create index on %I (s)$i$, t);
    assert false, 'a btree over 2 MB incompressible text must be refused';
  exception when program_limit_exceeded then null;
  end;
  execute format('create index %I on %I (md5(s))', t || '_md5', t);
  execute format('create index %I on %I using hash (s)', t || '_hash', t);
  execute format($i$select count(*) from %I where md5(s) = md5(repeat('z', 1000000))$i$, t) into n;
  assert n = 1, 'expression index finds the 1 MB value, got ' || n;
  execute format($i$select count(*) from %I where s = repeat('z', 1000000)$i$, t) into n;
  assert n = 1, 'hash index equality on a large value, got ' || n;
  execute format($i$select count(*) from %I where s = repeat('y', 1000000)$i$, t) into n;
  assert n = 0, 'hash index misses an absent large value';

  -- delete of toasted rows
  execute format('delete from %I where id >= 100000', t);
  execute format('select count(*) from %I', t) into n;
  assert n = 13, '16 rows minus 3 deleted leaves 13, got ' || n;
end $$;
rollback;

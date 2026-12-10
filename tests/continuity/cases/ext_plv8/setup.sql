-- Guard: plv8 is only shipped for PostgreSQL 15. Where the extension is not
-- available, report that and exit successfully (conform.sh reports "n/a").
select exists (select 1 from pg_available_extensions where name = 'plv8') as avail \gset
\if :avail
\else
  \echo continuity: ext_plv8 not applicable: plv8 is not available on this server
  \quit
\endif

-- ext_plv8 setup: the extension, one table, and LANGUAGE plv8 functions:
-- stats() computes a JSON summary in JS; store_doc() and lookup_doc() round
-- trip through the table with plv8.execute. No rows: populate.sql adds them.
create extension if not exists plv8;

create schema ts_ext_plv8;

create table ts_ext_plv8.docs (
  id     int primary key,
  body   jsonb not null,
  nwords int not null
);

create function ts_ext_plv8.stats(nums int[]) returns json
language plv8 immutable as $$
  var sum = 0, max = null;
  for (var i = 0; i < nums.length; i++) {
    sum += nums[i];
    if (max === null || nums[i] > max) max = nums[i];
  }
  return { n: nums.length, sum: sum, max: max, sorted: nums.slice().sort(function (a, b) { return a - b; }) };
$$;

create function ts_ext_plv8.store_doc(doc_id int, doc jsonb) returns int
language plv8 as $$
  var words = String(doc.text).split(/\s+/).filter(function (w) { return w.length > 0; });
  plv8.execute(
    'insert into ts_ext_plv8.docs (id, body, nwords) values ($1, $2, $3) ' +
    'on conflict (id) do update set body = excluded.body, nwords = excluded.nwords',
    [doc_id, doc, words.length]);
  return words.length;
$$;

create function ts_ext_plv8.lookup_doc(doc_id int) returns text
language plv8 stable as $$
  var rows = plv8.execute('select body, nwords from ts_ext_plv8.docs where id = $1', [doc_id]);
  if (rows.length === 0) return null;
  return rows[0].body.title + '/' + rows[0].nwords;
$$;

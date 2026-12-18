-- core_types verify: read-only. Every value must round-trip, user-defined types
-- must keep their semantics (enum sort order, domain checks, range/multirange
-- operators) and the indexes built on them must still give the same answers.
-- Deliberately NOT asserting enumsortorder values: a pg_dump/restore legitimately
-- renumbers them; only the resulting order matters.
begin transaction read only;
set local search_path to ts_core_types, public, extensions;

-- enum: declared order is sad < meh < ok < happy < ecstatic
do $$
declare
  r text;
begin
  assert enum_range(null::mood)::text = '{sad,meh,ok,happy,ecstatic}',
         'enum_range must follow sort order, got ' || enum_range(null::mood)::text;
  select string_agg(id::text, ',' order by mood, id) into r from items;
  assert r = '2,4,3,1,6,5', 'ORDER BY mood must follow enum sort order (ids), got ' || r;
  select string_agg(id::text, ',' order by mood desc, id) into r from items;
  assert r = '5,1,6,3,4,2', 'ORDER BY mood desc, got ' || r;
  assert 'meh'::mood < 'ok' and 'ok'::mood < 'happy' and 'ecstatic'::mood > 'happy', 'enum comparison operators';
  assert (select max(mood) from items) = 'ecstatic' and (select min(mood) from items) = 'sad', 'enum min/max aggregates';
  assert (select count(*) from items where mood between 'meh' and 'happy') = 4, 'enum range predicate (index-capable)';
  assert enum_first(null::mood) = 'sad' and enum_last(null::mood) = 'ecstatic', 'enum_first/enum_last';
  assert (select count(*) from pg_enum where enumtypid = 'mood'::regtype) = 5, 'five enum labels';
  -- arrays of enum compare element-wise by sort order
  assert '{sad,ok}'::mood[] < '{meh}'::mood[], 'array of enum comparison uses enum order';
  select string_agg(id::text, ',' order by moods, id) into r from items;
  assert r = '2,4,3,6,1,5', 'ORDER BY enum array (ids), got ' || r;
  assert (select moods from items where id = 4) = '{sad,meh,ok,happy,ecstatic}', 'enum array round-trips';
  assert (select array_agg(m order by m) from items, unnest(moods) m where id = 3) = '{meh,ok,ok}', 'enum array sorts by enum order';
  assert (select count(*) from items where moods @> '{ok}') = 2, 'enum array containment';
end $$;

-- domains
do $$
begin
  assert (select count(*) from pg_constraint where contypid = 'zip'::regtype and conname = 'zip_format') = 1, 'zip domain keeps its named check';
  assert (select typnotnull from pg_type where oid = 'posint'::regtype), 'posint domain is NOT NULL';
  assert (select typdefault from pg_type where oid = 'posint'::regtype) = '1', 'posint domain default';
  assert (select sum(qty) from items) = 28, 'domain-typed column sum';
  assert (select pg_typeof(qty)::text from items where id = 1) = 'posint', 'column keeps its domain type';
  assert (select count(*) from items where (addr).zip = '00000'::zip) = 1, 'domain comparison inside composite';
end $$;

-- composites and arrays of composites
do $$
begin
  assert (select (addr).city from items where id = 1) = 'Springfield', 'composite field access';
  assert (select addr from items where id = 4)::text = '("4 Oak","Capital City",99999)', 'composite text output, got ' || (select addr from items where id = 4)::text;
  assert (select addr is null from items where id = 2), 'null composite is null';
  assert (select (addr).city is null and addr is distinct from null and (addr).line1 = '3 Elm' from items where id = 3), 'composite with a null field is not null';
  assert (select cardinality(addrs) from items where id = 1) = 2, 'composite array length';
  assert (select (addrs[2]).city from items where id = 1) = 'Shelbyville', 'composite array element access';
  assert (select count(*) from items where addr = row('1 Main St', 'Springfield', '12345')::address) = 1, 'composite equality';
  assert (select count(*) from items where addr < row('3', 'z', '00000')::address) = 1, 'composite ordering (record comparison)';
  assert (select array_agg(c order by c) from items, unnest(addrs) c where id = 1) = array[row('1 Main St', 'Springfield', '12345')::address, row('9 Side Rd', 'Shelbyville', '54321')::address],
         'composite array sorted by composite order';
end $$;

-- ranges and multiranges (built-in and custom)
do $$
begin
  assert (select valid from items where id = 4)::text = '[2023-12-31,2024-01-02)', 'daterange canonicalizes to [,) form';
  assert (select valid from items where id = 3) = 'empty', 'empty range';
  assert (select upper_inf(valid) from items where id = 2), 'unbounded upper';
  assert (select array_agg(id order by id) from items where valid @> '2024-01-15'::date) = '{1,5}', 'range containment, got ' || (select array_agg(id order by id) from items where valid @> '2024-01-15'::date)::text;
  assert (select array_agg(id order by id) from items where valid && daterange('2024-01-01', '2024-01-02')) = '{1,4,5}', 'range overlap';
  assert (select slots::text from items where id = 4) = '{[1,3)}', 'multirange merges adjacent ranges, got ' || (select slots::text from items where id = 4);
  assert (select slots::text from items where id = 1) = '{[1,5),[10,20)}', 'multirange round-trips';
  assert (select count(*) from items where slots @> 12) = 2, 'multirange contains element';
  assert (select range_agg(valid)::text from items where id in (1, 2)) = '{[2024-01-01,)}', 'range_agg merges';
  assert (select score from items where id = 1)::text = '[1.5,2.5]', 'custom range keeps inclusive numeric bounds';
  assert (select scores::text from items where id = 4) = '{[1,4)}', 'custom multirange merges overlap';
  assert (select pg_typeof(scores)::text from items where id = 1) = 'score_multirange', 'custom range has implicit multirange type';
  assert (select lower(score) from items where id = 4) = 10 and (select upper_inf(score) from items where id = 4), 'custom range accessors';
  assert (select count(*) from items where score && '[2,3]'::score_range) = 3, 'custom range overlap';
  assert (select count(*) from items where score = 'empty') = 1, 'custom empty range';
end $$;

-- jsonb
do $$
begin
  assert (select doc ->> 'name' from items where id = 1) = 'one', 'jsonb ->>';
  assert (select doc #>> '{n,y,1}' from items where id = 1) = '2', 'jsonb path extraction';
  assert (select jsonb_array_length(doc) from items where id = 3) = 5, 'top-level jsonb array';
  assert (select doc ->> 'name' from items where id = 4) = 'four "quoted"', 'jsonb escapes';
  assert (select doc ->> 'unicode' from items where id = 4) = U&'caf\00e9', 'jsonb unicode escape';
  assert (select (doc -> 'big')::text from items where id = 4) = '12345678901234567890', 'jsonb keeps big numerics exactly';
  assert (select array_agg(id order by id) from items where doc @> '{"n":{"x":1}}') = '{1}', 'jsonb containment, nested';
  assert (select array_agg(id order by id) from items where doc ? 'tags') = '{1,2,5}', 'jsonb key existence';
  assert (select array_agg(id order by id) from items where doc @> '{"name":"six"}') = '{6}', 'jsonb containment';
  assert (select doc::text from items where id = 5) = '{"name": "five", "tags": ["z", "a"]}', 'jsonb output normalizes key order, got ' || (select doc::text from items where id = 5);
  assert (select doc = '{"n":null,"tags":[],"name":"two"}' from items where id = 2), 'jsonb equality ignores key order';
  assert (select jsonb_path_query_first(doc, '$.n.y[*] ? (@ > 1)')::text from items where id = 1) = '2', 'jsonpath';
end $$;

commit;

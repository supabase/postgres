-- core_json populate: the same 12 documents in both tables. Text literals, so
-- what is stored depends on jsonb's input normalisation (key order, duplicate
-- keys, numeric text, \u escapes), which verify.sql then checks.
--   1 nested + array     2 numeric 25.0     3 null/empty array/bool
--   4 duplicate keys     5 unicode escape + big numeric + exponent
--   6 top-level scalar   7 top-level array  8,9 arrays of objects with timestamps
--   10..12 shapes for the jsonpath-on-GIN cases (NOT over AND, age 25)
begin;
insert into ts_core_json.docs_ops values
  (1,  '{"name":"alice","age":30,"tags":["a","b"],"addr":{"city":"Paris","zip":"75001"}}'),
  (2,  '{"name":"bob","age":25.0,"tags":["b","c"],"addr":{"city":"Rome"}}'),
  (3,  '{"name":"carol","age":null,"tags":[],"active":true}'),
  (4,  '{"b":1,"a":2,"b":3}'),
  (5,  '{"u":"éA","big":12345678901234567890.123456789,"neg":-0.0010,"exp":1e3}'),
  (6,  '"a scalar"'),
  (7,  '[1,2,{"k":"v"}]'),
  (8,  '{"items":[{"sku":"x1","qty":2,"price":9.99},{"sku":"y2","qty":5,"price":1.5}],"ts":"2024-03-10T12:00:00+00:00"}'),
  (9,  '{"items":[{"sku":"z9","qty":0,"price":0}],"ts":"2025-01-15T08:00:00+00:00","bad":false,"coauthors":98}'),
  (10, '{"bad":true,"coauthors":98}'),
  (11, '{}'),
  (12, '{"age":25}');
insert into ts_core_json.docs_pp select * from ts_core_json.docs_ops;
commit;

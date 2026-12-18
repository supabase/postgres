-- core_types populate: 6 rows covering every enum label, NULLs, empty and
-- unbounded ranges, multiranges, nested arrays and jsonb of every shape.
set search_path to ts_core_types, public, extensions;

insert into items (id, mood, qty, addr, addrs, moods, valid, slots, score, scores, doc) values
 (1, 'happy', 3, row('1 Main St', 'Springfield', '12345'),
  array[row('1 Main St', 'Springfield', '12345')::address, row('9 Side Rd', 'Shelbyville', '54321')::address],
  '{happy,sad}', '[2024-01-01,2024-02-01)', '{[1,5),[10,20)}', '[1.5,2.5]', '{[0,1),[5,6)}',
  '{"name":"one","tags":["a","b"],"n":{"x":1,"y":[1,2,3]},"flag":true}'),
 (2, 'sad', 1, null, '{}', '{}', '[2024-02-01,)', '{}', '(,3)', null,
  '{"name":"two","tags":[],"n":null}'),
 (3, 'ok', 10, row('3 Elm', null, '00000'), '{}', '{ok,meh,ok}', 'empty', '{[100,200)}', 'empty', '{}',
  '[1,"two",{"three":3},null,2.50]'),
 (4, 'meh', 2, row('4 Oak', 'Capital City', '99999'), '{}', '{sad,meh,ok,happy,ecstatic}',
  '[2023-12-31,2024-01-01]', '{[1,2),[2,3)}', '[10,)', '{[1,3),[2,4)}',
  '{"name":"four \"quoted\"","unicode":"café","big":12345678901234567890}'),
 (5, 'ecstatic', 7, null, '{}', '{ecstatic}', '(,)', '{(,)}', '(,)', '{(,)}', '{"tags":["z","a"],"name":"five"}'),
 (6, 'happy', 5, row('6 Pine', 'Ogdenville', '11111'), '{}', '{happy}', '[2025-06-15,2025-06-16)', '{[7,8)}', '[1,2)', '{[1,2)}',
  '{"name":"six","n":{"x":2}}');

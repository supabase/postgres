-- core_queries exercise: planner/executor features with literal expectations
-- and explicit ordering: CTEs (MATERIALIZED / NOT MATERIALIZED / recursive /
-- writable), window functions with frames, LATERAL, GROUPING SETS/ROLLUP/CUBE,
-- set-returning functions, DISTINCT ON, FILTER aggregates, MERGE (the PG17-only
-- RETURNING/merge_action()/NOT MATCHED BY SOURCE parts run behind \if), arrays
-- and strings. Text ordering uses COLLATE "C" so no result depends on the
-- database collation. Temp objects only; rolled back; concurrency-safe.
begin;

create temp table tsx_core_queries_emp (id int primary key, dept text not null, name text not null, salary int not null, mgr int, hired date not null);
insert into tsx_core_queries_emp values
  (1, 'eng',   'ada',  150, null, '2020-01-15'),
  (2, 'eng',   'bob',  120, 1,    '2021-03-01'),
  (3, 'eng',   'cy',   120, 1,    '2022-07-10'),
  (4, 'ops',   'dee',  100, 1,    '2020-11-30'),
  (5, 'ops',   'eli',   90, 4,    '2023-02-14'),
  (6, 'ops',   'fay',   90, 4,    '2023-05-05'),
  (7, 'sales', 'gus',   80, 1,    '2021-09-09'),
  (8, 'sales', 'hal',   70, 7,    '2024-01-02'),
  (9, 'hr',    'ivy',   60, null, '2019-06-06');
create temp sequence tsx_core_queries_seq;

-- CTEs
do $$
declare
  va int;
  vb int;
  vt text;
begin
  assert (select array_agg(id || ':' || depth || ':' || path order by path)
            from (with recursive t (id, depth, path) as (
                    select id, 0, id::text from tsx_core_queries_emp where id = 1
                    union all
                    select e.id, t.depth + 1, t.path || '.' || e.id from tsx_core_queries_emp e join t on e.mgr = t.id)
                  select * from t) s)
         = array['1:0:1', '2:1:1.2', '3:1:1.3', '4:1:1.4', '5:2:1.4.5', '6:2:1.4.6', '7:1:1.7', '8:2:1.7.8'], 'recursive CTE hierarchy';
  assert (with recursive n (i) as (select 1 union all select i + 1 from n where i < 100) select sum(i) from n) = 5050, 'recursive counter sums to 5050';
  assert (with recursive f (a, b) as (select 0, 1 union all select b, a + b from f where b < 1000) select max(b) from f) = 1597, 'recursive fibonacci';
  assert (with recursive c (x) as (select 1 union select (x % 3) + 1 from c) select count(*) from c) = 3, 'recursive UNION de-duplicates and terminates on a cycle';
  assert (with recursive t (n) as (values (1) union all select n + 1 from t where n < 5) select array_agg(n order by n desc) from t) = array[5, 4, 3, 2, 1], 'recursive CTE with VALUES seed';

  assert (with m as materialized (select dept, sum(salary) s from tsx_core_queries_emp group by dept) select array_agg(dept order by s desc, dept) from m) = array['eng', 'ops', 'sales', 'hr'], 'materialized CTE';
  assert (with m as not materialized (select dept, sum(salary) s from tsx_core_queries_emp group by dept) select array_agg(dept order by s desc, dept) from m) = array['eng', 'ops', 'sales', 'hr'], 'not materialized CTE';
  -- a volatile expression in a CTE is evaluated once per CTE scan result, however often it is referenced
  with m as materialized (select nextval('tsx_core_queries_seq') v) select (select v from m), (select v from m) into va, vb;
  assert va = vb and va = 1, format('materialized volatile CTE evaluated once: %s, %s', va, vb);
  -- data-modifying CTE: the insert is visible to the outer query only through RETURNING
  create temp table tsx_core_queries_w (id int, v text);
  with ins as (insert into tsx_core_queries_w values (1, 'a'), (2, 'b') returning id) select count(*) into va from ins;
  assert va = 2, 'writable CTE returns the inserted rows, got ' || va;
  with del as (delete from tsx_core_queries_w where id = 1 returning v), upd as (update tsx_core_queries_w set v = 'B' where id = 2 returning v)
    select (select v from del) || (select v from upd) into vt;
  assert vt = 'aB', 'two writable CTEs in one statement, got ' || coalesce(vt, 'null');
  assert (select array_agg(id || v) from tsx_core_queries_w) = array['2B'], 'writable CTE effects persisted';
  -- SEARCH / CYCLE clauses
  assert (with recursive t (id, mgr) as (select id, mgr from tsx_core_queries_emp where id = 1 union all select e.id, e.mgr from tsx_core_queries_emp e join t on e.mgr = t.id)
            search depth first by id set ord
          select array_agg(id order by ord) from t) = array[1, 2, 3, 4, 5, 6, 7, 8], 'SEARCH DEPTH FIRST';
  assert (with recursive t (id, mgr) as (select id, mgr from tsx_core_queries_emp where id = 1 union all select e.id, e.mgr from tsx_core_queries_emp e join t on e.mgr = t.id)
            search breadth first by id set ord
          select array_agg(id order by ord) from t) = array[1, 2, 3, 4, 7, 5, 6, 8], 'SEARCH BREADTH FIRST';
  assert (with recursive g (a, b) as (values (1, 2), (2, 3), (3, 1)), r (x, y) as (select a, b from g where a = 1 union all select g.a, g.b from g join r on g.a = r.y) cycle x set is_cycle using path
          select count(*) filter (where is_cycle) from r) = 1, 'CYCLE clause flags the repeated node';
end $$;

-- Window functions
do $$
begin
  assert (select array_agg(r || '/' || d order by id) from (select id, rank() over (order by salary desc) r, dense_rank() over (order by salary desc) d from tsx_core_queries_emp) s)
         = array['1/1', '2/2', '2/2', '4/3', '5/4', '5/4', '7/5', '8/6', '9/7'], 'rank vs dense_rank with ties';
  assert (select array_agg(rn::int order by id) from (select id, row_number() over (partition by dept order by salary desc, id) rn from tsx_core_queries_emp) s)
         = array[1, 2, 3, 1, 2, 3, 1, 2, 1], 'row_number per partition';
  assert (select array_agg(s::int order by id) from (select id, sum(salary) over (order by id rows unbounded preceding) s from tsx_core_queries_emp) q)
         = array[150, 270, 390, 490, 580, 670, 750, 820, 880], 'running sum';
  assert (select array_agg(s::int order by id) from (select id, sum(salary) over (order by salary range between unbounded preceding and current row) s from tsx_core_queries_emp) q)
         = array[880, 730, 730, 490, 390, 390, 210, 130, 60], 'RANGE frame includes peers';
  assert (select array_agg(s::int order by id) from (select id, sum(salary) over (order by id rows between 1 preceding and 1 following) s from tsx_core_queries_emp) q)
         = array[270, 390, 340, 310, 280, 260, 240, 210, 130], 'sliding ROWS frame';
  assert (select array_agg(s::int order by id) from (select id, sum(salary) over (order by id rows between 1 preceding and 1 following exclude current row) s from tsx_core_queries_emp) q)
         = array[120, 270, 220, 210, 190, 170, 160, 140, 70], 'EXCLUDE CURRENT ROW';
  assert (select array_agg(s::int order by id) from (select id, count(*) over (order by salary groups between 1 preceding and current row) s from tsx_core_queries_emp) q)
         = array[3, 3, 3, 3, 3, 3, 2, 2, 1], 'GROUPS frame counts whole peer groups';
  assert (select array_agg(l order by id) from (select id, lag(salary) over (order by id) l from tsx_core_queries_emp) q) = array[null, 150, 120, 120, 100, 90, 90, 80, 70]::int[], 'lag';
  assert (select array_agg(l order by id) from (select id, lead(salary, 2, -1) over (order by id) l from tsx_core_queries_emp) q) = array[120, 100, 90, 90, 80, 70, 60, -1, -1], 'lead with offset and default';
  assert (select array_agg(f || l order by id) from (select id, first_value(name) over w f, last_value(name) over w l
                                                       from tsx_core_queries_emp window w as (partition by dept order by id rows between unbounded preceding and unbounded following)) q)
         = array['adacy', 'adacy', 'adacy', 'deefay', 'deefay', 'deefay', 'gushal', 'gushal', 'ivyivy'], 'first_value / last_value over a full frame';
  assert (select array_agg(l order by id) from (select id, last_value(name) over (partition by dept order by id) l from tsx_core_queries_emp) q)
         = array['ada', 'bob', 'cy', 'dee', 'eli', 'fay', 'gus', 'hal', 'ivy'], 'last_value with the default frame is the current row';
  assert (select x from (select id, nth_value(name, 2) over (order by id rows between unbounded preceding and unbounded following) x from tsx_core_queries_emp) q where id = 1) = 'bob', 'nth_value';
  assert (select array_agg(nt order by id) from (select id, ntile(3) over (order by id) nt from tsx_core_queries_emp) q) = array[1, 1, 1, 2, 2, 2, 3, 3, 3], 'ntile';
  assert (select array_agg(round(cd::numeric, 3) order by id) from (select id, cume_dist() over (order by salary) cd from tsx_core_queries_emp) q)
         = array[1.000, 0.889, 0.889, 0.667, 0.556, 0.556, 0.333, 0.222, 0.111]::numeric[], 'cume_dist';
  assert (select array_agg(round(pr::numeric, 3) order by id) from (select id, percent_rank() over (order by salary) pr from tsx_core_queries_emp) q)
         = array[1.000, 0.750, 0.750, 0.625, 0.375, 0.375, 0.250, 0.125, 0.000]::numeric[], 'percent_rank';
  assert (select array_agg(sum_dept::int order by id) from (select id, sum(salary) over (partition by dept) sum_dept from tsx_core_queries_emp) q)
         = array[390, 390, 390, 280, 280, 280, 150, 150, 60], 'partition aggregate';
  assert (select x from (select id, sum(salary) filter (where dept = 'eng') over () x from tsx_core_queries_emp) q where id = 9) = 390, 'FILTER on a window aggregate';
  assert (select array_agg(id order by id) from (select id, rank() over (partition by dept order by salary desc) r from tsx_core_queries_emp) q where r = 1) = array[1, 4, 7, 9], 'top earner per dept via rank filter in a subquery';
  assert (select array_agg(c::int order by id) from (select id, count(*) over (order by hired range between interval '1 year' preceding and current row) c from tsx_core_queries_emp) q)
         = array[2, 2, 2, 2, 2, 3, 3, 3, 1], 'RANGE frame with an interval offset';
end $$;

-- LATERAL, DISTINCT ON, grouping sets, FILTER and ordered-set aggregates, set operations
do $$
begin
  assert (select array_agg(d.dept || ':' || t.name order by d.dept, t.rn)
            from (select distinct dept from tsx_core_queries_emp) d
            cross join lateral (select name, row_number() over (order by salary desc, id) rn from tsx_core_queries_emp e where e.dept = d.dept order by salary desc, id limit 2) t)
         = array['eng:ada', 'eng:bob', 'hr:ivy', 'ops:dee', 'ops:eli', 'sales:gus', 'sales:hal'], 'top 2 per department via LATERAL';
  assert (select array_agg(d.dept || ':' || coalesce(t.name, '-') order by d.dept)
            from (values ('eng'), ('none'), ('hr')) d (dept)
            left join lateral (select name from tsx_core_queries_emp e where e.dept = d.dept order by salary, id limit 1) t on true)
         = array['eng:bob', 'hr:ivy', 'none:-'], 'LEFT JOIN LATERAL keeps rows with no match (lowest earner)';
  assert (select count(*) from tsx_core_queries_emp e, lateral generate_series(1, e.id) g) = 45, 'lateral set-returning function: sum of ids';
  assert (select array_agg(x order by x) from (values ('{"a":[3,1]}'::jsonb), ('{"a":[2]}')) v (j), lateral jsonb_array_elements_text(v.j -> 'a') x) = array['1', '2', '3'], 'lateral jsonb_array_elements_text';
  assert (select array_agg(e.name order by e.name collate "C") from tsx_core_queries_emp e where exists (select 1 from tsx_core_queries_emp m where m.mgr = e.id)) = array['ada', 'dee', 'gus'], 'EXISTS semi-join';
  assert (select array_agg(e.name order by e.name collate "C") from tsx_core_queries_emp e where e.id not in (select mgr from tsx_core_queries_emp where mgr is not null)) = array['bob', 'cy', 'eli', 'fay', 'hal', 'ivy'], 'NOT IN anti-join (no NULLs in the subquery)';
  assert (select count(*) from tsx_core_queries_emp where id not in (select mgr from tsx_core_queries_emp)) = 0, 'NOT IN with a NULL in the subquery matches nothing';

  assert (select array_agg(dept || ':' || name order by dept) from (select distinct on (dept) dept, name from tsx_core_queries_emp order by dept, salary desc, id) q)
         = array['eng:ada', 'hr:ivy', 'ops:dee', 'sales:gus'], 'DISTINCT ON picks the first row per group';
  assert (select array_agg(salary order by salary desc) from (select distinct salary from tsx_core_queries_emp) q) = array[150, 120, 100, 90, 80, 70, 60], 'DISTINCT';

  assert (select array_agg(coalesce(dept, '*') || ':' || s order by g, dept) from (select dept, sum(salary) s, grouping(dept) g from tsx_core_queries_emp group by rollup (dept)) q)
         = array['eng:390', 'hr:60', 'ops:280', 'sales:150', '*:880'], 'ROLLUP with grand total';
  assert (select string_agg(coalesce(dept, '*') || '/' || coalesce(big::text, '*') || '=' || s, ' ' order by g, dept, big)
            from (select dept, salary >= 100 as big, count(*) s, grouping(dept, salary >= 100) g from tsx_core_queries_emp group by cube (dept, salary >= 100)) q)
         = 'eng/true=3 hr/false=1 ops/false=2 ops/true=1 sales/false=2 eng/*=3 hr/*=1 ops/*=3 sales/*=2 */false=5 */true=4 */*=9', 'CUBE of two keys with grouping()';
  assert (select string_agg(coalesce(dept, '*') || '/' || coalesce(m::text, '*') || '=' || s, ' ' order by g, dept, m)
            from (select dept, mgr is null as m, sum(salary) s, grouping(dept, mgr is null) g from tsx_core_queries_emp group by grouping sets ((dept), (mgr is null), ())) q)
         = 'eng/*=390 hr/*=60 ops/*=280 sales/*=150 */false=670 */true=210 */*=880', 'GROUPING SETS';
  assert (select array_agg(dept order by dept) from (select dept from tsx_core_queries_emp group by dept having sum(salary) > 200) q) = array['eng', 'ops'], 'HAVING';

  assert (select string_agg(dept || ':' || n, ',' order by dept) from (select dept, string_agg(name, '+' order by salary desc, name) n from tsx_core_queries_emp group by dept) q)
         = 'eng:ada+bob+cy,hr:ivy,ops:dee+eli+fay,sales:gus+hal', 'string_agg with ORDER BY';
  assert (select (count(*) filter (where salary >= 100), sum(salary) filter (where dept = 'eng'), array_agg(name order by name) filter (where mgr = 1), bool_and(salary > 50), bool_or(salary > 149), every(salary > 60))::text
            from tsx_core_queries_emp) = '(4,390,"{bob,cy,dee,gus}",t,t,f)', 'FILTER aggregates and bool aggregates';
  assert (select avg(salary) filter (where dept = 'ops') from tsx_core_queries_emp)::text = '93.3333333333333333', 'avg over int is numeric with 16 decimals';
  assert (select percentile_cont(0.5) within group (order by salary) from tsx_core_queries_emp) = 90 and (select percentile_disc(0.5) within group (order by salary) from tsx_core_queries_emp) = 90, 'median';
  assert (select percentile_cont(array[0.25, 0.75]) within group (order by salary) from tsx_core_queries_emp) = array[80, 120]::float8[], 'quartiles';
  assert (select round(corr(salary, id)::numeric, 3) from tsx_core_queries_emp) = -0.972 and (select round(stddev_pop(salary)::numeric, 3) from tsx_core_queries_emp) = 26.574, 'statistical aggregates (rounded)';
  assert (select count(distinct salary) from tsx_core_queries_emp) = 7 and (select count(*) filter (where dept is null) from tsx_core_queries_emp) = 0, 'count(distinct)';
  assert (select count(*) from (select 1 from tsx_core_queries_emp where false group by dept) q) = 0 and (select count(*) from tsx_core_queries_emp where false) = 0 and (select sum(salary) from tsx_core_queries_emp where false) is null, 'aggregates over empty input';

  assert (select array_agg(x order by x) from (select dept x from tsx_core_queries_emp union select 'zzz') q) = array['eng', 'hr', 'ops', 'sales', 'zzz'], 'UNION';
  assert (select count(*) from (select dept from tsx_core_queries_emp union all select dept from tsx_core_queries_emp) q) = 18, 'UNION ALL';
  assert (select array_agg(x order by x) from (select dept x from tsx_core_queries_emp intersect select unnest(array['ops', 'hr', 'x'])) q) = array['hr', 'ops'], 'INTERSECT';
  assert (select array_agg(x order by x) from (select dept x from tsx_core_queries_emp except select 'eng') q) = array['hr', 'ops', 'sales'], 'EXCEPT';
  assert (select count(*) from (select salary from tsx_core_queries_emp except all select 120) q) = 8, 'EXCEPT ALL removes one copy per matching row';
  assert (select array_agg(x order by x) from (values (1), (null), (2)) v (x)) = array[1, 2, null]::int[], 'NULLs sort last ascending';
  assert (select array_agg(x order by x desc nulls last) from (values (1), (null), (2)) v (x)) = array[2, 1, null]::int[], 'NULLS LAST';
  assert (select array_agg(x order by x nulls first) from (values (1), (null), (2)) v (x)) = array[null, 1, 2]::int[], 'NULLS FIRST';
  assert (select array_agg(id order by id) from tsx_core_queries_emp order by 1 limit 1) = array[1, 2, 3, 4, 5, 6, 7, 8, 9], 'aggregate under LIMIT';
  assert (select array_agg(id) from (select id from tsx_core_queries_emp order by id offset 2 limit 3) q) = array[3, 4, 5], 'OFFSET/LIMIT';
  assert (select array_agg(id) from (select id from tsx_core_queries_emp order by salary desc, id fetch first 2 rows with ties) q) = array[1, 2], 'FETCH FIRST WITH TIES with a unique sort key behaves like LIMIT';
  assert (select array_agg(id order by id) from (select id from tsx_core_queries_emp order by salary desc fetch first 3 rows with ties) q) = array[1, 2, 3], 'FETCH FIRST WITH TIES keeps peers';
  assert (select array_agg(t.id order by t.id) from tsx_core_queries_emp t tablesample bernoulli (100) repeatable (1)) = array[1, 2, 3, 4, 5, 6, 7, 8, 9], 'TABLESAMPLE 100 percent returns every row';
  assert (select count(*) from tsx_core_queries_emp a join tsx_core_queries_emp b on a.mgr = b.id) = 7, 'self join: 7 employees have a manager';
  assert (select count(*) from tsx_core_queries_emp a full join (values (1), (99)) v (i) on a.id = v.i) = 10, 'FULL JOIN keeps unmatched on both sides';
  assert (select array_agg(a.id order by a.id) from tsx_core_queries_emp a left join tsx_core_queries_emp b on b.mgr = a.id and b.id > 100 where b.id is null) = array[1, 2, 3, 4, 5, 6, 7, 8, 9], 'anti-join via LEFT JOIN';
  assert (select array_agg(id order by id) from tsx_core_queries_emp where (dept, salary) in (('eng', 120), ('ops', 90))) = array[2, 3, 5, 6], 'row-wise IN';
  assert (select array_agg(id order by id) from tsx_core_queries_emp where (dept, salary) > ('ops', 95)) = array[4, 7, 8], 'row comparison is lexicographic';
  assert (select case when salary >= 120 then 'high' when salary >= 90 then 'mid' else 'low' end from tsx_core_queries_emp where id = 5) = 'mid', 'CASE';
  assert (select coalesce(null::int, nullif(5, 5), 7)) = 7 and (select greatest(1, null, 3)) = 3 and (select least('b', 'a', null)) = 'a', 'COALESCE/NULLIF/GREATEST/LEAST';
  assert (select null is distinct from null) is false and (select 1 is distinct from null) and (select null::int = null::int) is null, 'NULL comparison rules';
  assert (select true and null) is null and (select false and null) = false and (select true or null) = true, 'three-valued logic';
end $$;

-- Set-returning functions, generate_series, arrays
do $$
begin
  assert (select array_agg(g) from generate_series(1, 10, 3) g) = array[1, 4, 7, 10], 'generate_series with a step';
  assert (select array_agg(g) from generate_series(5, 1, -2) g) = array[5, 3, 1], 'descending generate_series';
  assert (select count(*) from generate_series(1, 0)) = 0 and (select count(*) from generate_series(1, 5, -1)) = 0, 'empty generate_series';
  assert (select array_agg(g::text order by g) from generate_series(0.5::numeric, 2.0::numeric, 0.5::numeric) g) = array['0.5', '1.0', '1.5', '2.0'], 'numeric generate_series';
  assert (select count(*) from generate_series('2024-02-27 00:00'::timestamp, '2024-03-02 00:00'::timestamp, interval '1 day')) = 5, 'timestamp series over a leap day';
  assert (select array_agg(a || b order by o) from unnest(array[1, 2, 3], array['x', 'y']) with ordinality as t (a, b, o)) = array['1x', '2y', null]::text[], 'unnest of two arrays zips and pads with NULL';
  assert (select array_agg(x::text || ':' || o order by o) from unnest(array['a', 'b', 'c']) with ordinality as t (x, o)) = array['a:1', 'b:2', 'c:3'], 'WITH ORDINALITY';
  assert (select array_agg(i || ',' || coalesce(j::text, '-') order by i) from rows from (generate_series(1, 3), generate_series(10, 11)) as t (i, j)) = array['1,10', '2,11', '3,-'], 'ROWS FROM pads the shorter function with NULLs';
  assert (select array_agg(s order by o) from regexp_split_to_table('a1b22c333d', '[0-9]+') with ordinality t (s, o)) = array['a', 'b', 'c', 'd'], 'regexp_split_to_table';
  assert (select array_agg(s order by o) from string_to_table('a,b,,c', ',') with ordinality t (s, o)) = array['a', 'b', '', 'c'], 'string_to_table';
  assert (select array_agg(i order by i) from generate_subscripts(array['x', 'y', 'z'], 1) i) = array[1, 2, 3], 'generate_subscripts';
  assert (select array_agg(k || '=' || v order by k) from jsonb_each_text('{"b": 2, "a": 1}') as t (k, v)) = array['a=1', 'b=2'], 'jsonb_each_text';
  assert (select array_agg(a || ':' || coalesce(b::text, '-')) from (select generate_series(1, 3) a, generate_series(1, 2) b) q) = array['1:1', '2:2', '3:-'], 'set-returning functions in the select list run in lockstep, padded with NULL';

  -- arrays
  assert array_cat(array[1, 2], array[3]) = array[1, 2, 3] and array_append(array[1], 2) = array[1, 2] and array_prepend(0, array[1]) = array[0, 1], 'cat/append/prepend';
  assert array[1, 2] || array[3, 4] = array[1, 2, 3, 4] and 5 || array[6] = array[5, 6], '|| on arrays';
  assert array_position(array['a', 'b', 'c', 'b'], 'b') = 2 and array_positions(array['a', 'b', 'c', 'b'], 'b') = array[2, 4] and array_position(array[1], 9) is null, 'array_position(s)';
  assert array_remove(array[1, 2, 1, 3], 1) = array[2, 3] and array_replace(array[1, 2, 1], 1, 9) = array[9, 2, 9], 'array_remove / array_replace';
  assert cardinality(array[[1, 2], [3, 4]]) = 4 and array_dims(array[[1, 2], [3, 4]]) = '[1:2][1:2]' and array_ndims(array[[1, 2], [3, 4]]) = 2 and array_length(array[[1, 2, 3], [4, 5, 6]], 2) = 3, 'dimensions';
  assert (array[10, 20, 30, 40])[2:3] = array[20, 30] and (array[10, 20, 30])[5] is null and (array[10, 20, 30])[2] = 20, 'slices and out-of-range subscripts';
  assert array_to_string(array[1, null, 3], ',') = '1,3' and array_to_string(array[1, null, 3], ',', '?') = '1,?,3', 'array_to_string null handling';
  assert string_to_array('a,b,,c', ',') = array['a', 'b', '', 'c'] and string_to_array('a,b,c', ',', 'b') = array['a', null, 'c'], 'string_to_array';
  assert string_to_array('abc', '') = array['abc'] and string_to_array('', ',') = '{}', 'string_to_array edge cases';
  assert array_fill(7, array[3]) = array[7, 7, 7] and array_fill(0, array[2, 2]) = array[[0, 0], [0, 0]], 'array_fill';
  assert array[1, 2, 3] @> array[2] and array[1, 2] <@ array[1, 2, 3] and array[1, 2] && array[2, 9] and not array[1] && array[2], 'array containment/overlap';
  assert 2 = any (array[1, 2, 3]) and 5 <> all (array[1, 2, 3]) and not (2 = all (array[2, 3])), 'ANY / ALL';
  assert array[1, 2, 3] < array[1, 2, 4] and array[1, 2] < array[1, 2, 0] and array[2] > array[1, 9], 'array comparison is element-wise, then by length';
  assert array[1, null] = array[1, null] and (array[1, null] is not distinct from array[1, null]), 'arrays with NULL elements compare equal';
  assert trim_array(array[1, 2, 3, 4], 2) = array[1, 2], 'trim_array';
end $$;

-- Strings: ASCII-only or collation-independent expectations
do $$
begin
  assert length('héllo') = 5 and octet_length('héllo') = 6 and char_length('日本') = 2 and bit_length('a') = 8, 'length in chars vs bytes (UTF8)';
  assert substr('abcdef', 2, 3) = 'bcd' and substr('abcdef', -1, 3) = 'a' and substr('abcdef', 4) = 'def' and left('abcdef', -2) = 'abcd' and right('abcdef', 2) = 'ef', 'substr/left/right';
  assert strpos('abcabc', 'ca') = 3 and position('x' in 'abc') = 0 and starts_with('abc', 'ab'), 'strpos/position/starts_with';
  assert replace('aXbXc', 'X', '--') = 'a--b--c' and translate('abc', 'ab', 'xy') = 'xyc' and translate('abc', 'ab', 'x') = 'xc', 'replace/translate';
  assert split_part('a,b,c', ',', 2) = 'b' and split_part('a,b,c', ',', 4) = '' and split_part('a,b,c', ',', -1) = 'c', 'split_part';
  assert lpad('7', 3, '0') = '007' and rpad('ab', 5, 'xy') = 'abxyx' and lpad('abcdef', 3) = 'abc' and repeat('ab', 3) = 'ababab' and reverse('abc') = 'cba', 'pad/repeat/reverse (lpad truncates)';
  assert btrim('xxabcxx', 'x') = 'abc' and ltrim('  a ') = 'a ' and rtrim('  a ') = '  a' and trim(both 'x' from 'xax') = 'a', 'trim family';
  assert initcap('hello wORLD-foo 3rd') = 'Hello World-Foo 3rd', 'initcap';
  assert upper('abc') = 'ABC' and lower('ABC') = 'abc' and ascii('A') = 65 and chr(97) = 'a' and to_hex(255) = 'ff' and to_hex(-1) = 'ffffffff', 'case/ascii/chr/to_hex';
  assert concat('a', null, 'b') = 'ab' and concat_ws('-', 'a', null, 'b') = 'a-b' and ('a' || null) is null and concat_ws('-', null, null) = '', 'concat null handling';
  assert format('%s|%I|%L|%5s|%-5s|%%', 'x', 'Mixed Case', 'it''s', 'ab', 'ab') = 'x|"Mixed Case"|''it''''s''|   ab|ab   |%', 'format specifiers';
  assert format('%2$s %1$s', 'world', 'hello') = 'hello world' and format('%L', null::text) = 'NULL', 'format positional and NULL';
  assert quote_ident('a b') = '"a b"' and quote_ident('ab') = 'ab' and quote_ident('select') = '"select"' and quote_literal('a''b') = '''a''''b''' and quote_nullable(null::text) = 'NULL', 'quoting';
  assert md5('abc') = '900150983cd24fb0d6963f7d28e17f72' and encode(sha256('abc'), 'hex') like 'ba7816bf%', 'hashes';
  assert overlay('abcdef' placing 'XY' from 2 for 3) = 'aXYef' and 'abc' like 'a_c' and 'abc' not like 'a%d' and 'ABC' ilike 'a%', 'overlay and LIKE';
  assert 'a%c' like 'a\%c' and 'abc' not like 'a\%c' and 'a_c' like 'a\_c' and 'abc' like 'a!_c' escape '!' is false, 'LIKE escapes';
  assert 'abc' similar to '(a|x)bc' and 'abd' ~ '^ab[cd]$' and 'ABC' ~* 'abc' and 'abc' !~ 'x', 'SIMILAR TO and regex operators';
  assert regexp_replace('foo123bar45', '[0-9]+', '#', 'g') = 'foo#bar#' and regexp_replace('foo123', '([a-z]+)([0-9]+)', '\2\1') = '123foo' and regexp_replace('AbC', 'B', 'x', 'i') = 'AxC', 'regexp_replace';
  assert regexp_match('key=value', '(\w+)=(\w+)') = array['key', 'value'] and regexp_match('abc', 'x') is null, 'regexp_match';
  assert (select array_agg(m[1] order by o) from regexp_matches('a1b22c333', '([0-9]+)', 'g') with ordinality as t (m, o)) = array['1', '22', '333'], 'regexp_matches g';
  assert regexp_count('abcabc', 'b') = 2 and regexp_substr('abc123def', '[0-9]+') = '123' and regexp_instr('abc123', '[0-9]') = 4 and regexp_like('abc', '^a'), 'PG15 regexp_count/substr/instr/like';
  assert (select string_agg(x, ',' order by x collate "C") from (values ('b'), ('A'), ('a'), ('B')) v (x)) = 'A,B,a,b', 'COLLATE "C" ordering is by byte';
  assert (select array_agg(x order by x collate "C") from (values ('é'), ('z'), ('Z'), ('a')) v (x)) = array['Z', 'a', 'z', 'é'], 'COLLATE "C" ordering puts multibyte after ASCII';
  assert 'a' < 'b' collate "C" and 'B' < 'a' collate "C" and 'a' = 'a' collate "C", 'C collation comparisons';
  assert unistr('d\0061t\+000061') = 'data' and unistr('\00e9') = 'é', 'unistr';
  assert normalize('a' || chr(776), nfc) = 'ä' and normalize('ä', nfd) = 'a' || chr(776) and 'a' || chr(776) is not normalized, 'unicode normalization (NFC/NFD)';
  assert convert_to('é', 'UTF8') = '\xc3a9' and convert_from('\xc3a9', 'UTF8') = 'é', 'convert_to / convert_from';
  assert 'abc'::text = 'abc ' is false and 'abc'::char(5) = 'abc'::char(3) and length('abc'::char(5)) = 3 and octet_length('abc'::char(5)) = 5, 'char(n) pads and ignores trailing spaces when comparing';
  assert length(sha256('x')::text) = 66 and gen_random_uuid() <> gen_random_uuid(), 'sha256 and uuid builtins';
end $$;

-- MERGE on temp tables (PG15 syntax)
create temp table tsx_core_queries_tgt (id int primary key, qty int not null, note text);
insert into tsx_core_queries_tgt values (1, 10, 'a'), (2, 20, 'b'), (3, 30, 'c');
merge into tsx_core_queries_tgt t
using (values (1, 5), (2, -20), (4, 40)) as s (id, delta)
on t.id = s.id
when matched and t.qty + s.delta = 0 then delete
when matched then update set qty = t.qty + s.delta, note = t.note || '+'
when not matched then insert (id, qty, note) values (s.id, s.delta, 'new');
do $$
begin
  assert (select array_agg(id || ':' || qty || ':' || note order by id) from tsx_core_queries_tgt) = array['1:15:a+', '3:30:c', '4:40:new'], 'MERGE: update, delete and insert in one statement';
end $$;
-- conditional insert with a skipped source row, and DO NOTHING
merge into tsx_core_queries_tgt t using (values (3, 1), (5, 0), (6, 6)) as s (id, delta) on t.id = s.id
when matched then do nothing
when not matched and s.delta > 0 then insert values (s.id, s.delta, 'cond');
do $$
begin
  assert (select array_agg(id order by id) from tsx_core_queries_tgt) = array[1, 3, 4, 6], 'MERGE: DO NOTHING and a conditional NOT MATCHED branch';
  assert (select qty from tsx_core_queries_tgt where id = 3) = 30, 'matched row untouched by DO NOTHING';
end $$;
-- MERGE with a source that matches a target row twice must fail
do $$
begin
  merge into tsx_core_queries_tgt t using (values (1, 1), (1, 2)) as s (id, delta) on t.id = s.id when matched then update set qty = s.delta;
  assert false, 'MERGE with two source rows for one target row must raise';
exception when cardinality_violation then null;
end $$;

select current_setting('server_version_num')::int >= 170000 as is17 \gset
\if :is17
-- PG17: MERGE ... RETURNING with merge_action(), WHEN NOT MATCHED BY SOURCE
create temp table tsx_core_queries_m17 (id int primary key, v text);
insert into tsx_core_queries_m17 values (1, 'one'), (2, 'two'), (3, 'three');
create temp table tsx_core_queries_m17_log (act text, id int, v text);
with m as (
  merge into tsx_core_queries_m17 t using (values (2, 'TWO'), (4, 'four')) as s (id, v) on t.id = s.id
  when matched then update set v = s.v
  when not matched then insert values (s.id, s.v)
  when not matched by source and t.id = 3 then delete
  returning merge_action() as act, t.id, t.v)
insert into tsx_core_queries_m17_log select * from m;
do $$
begin
  assert (select array_agg(act || ':' || id || ':' || v order by id) from tsx_core_queries_m17_log) = array['UPDATE:2:TWO', 'DELETE:3:three', 'INSERT:4:four'], 'MERGE RETURNING with merge_action()';
  assert (select array_agg(id || ':' || v order by id) from tsx_core_queries_m17) = array['1:one', '2:TWO', '4:four'], 'MERGE NOT MATCHED BY SOURCE deleted only id 3';
  -- UPDATE/INSERT/DELETE ... RETURNING old/new is PG18, so not used here
end $$;
\else
\echo continuity: core_queries skipped: MERGE RETURNING and NOT MATCHED BY SOURCE (PostgreSQL < 17)
\endif

rollback;

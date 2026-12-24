-- lquery: total length of one level's OR-variants overflows.

set role postgres;
create extension ltree with schema extensions;
reset role;

SELECT (repeat('x', 1000) || repeat('|' || repeat('x', 1000), 65))::lquery IS NOT NULL AS lq_totallen;
drop extension ltree;

-- core_rls populate: deterministic rows. 12 notes for 3 owners (4 each).
-- Owner k (1..3) is aaaaaaaa-0000-0000-0000-00000000000k; note i belongs to
-- owner (i - 1) % 3 + 1. Inserted as postgres, the table owner, which bypasses RLS.
insert into ts_core_rls.notes (id, owner, body)
select i,
       ('aaaaaaaa-0000-0000-0000-' || lpad(((i - 1) % 3 + 1)::text, 12, '0'))::uuid,
       'note ' || i
from generate_series(1, 12) as s (i);

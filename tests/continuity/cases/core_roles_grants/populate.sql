-- core_roles_grants populate: three deterministic rows, inserted as postgres (the owner).
insert into ts_core_roles_grants.items (id, pub, secret)
select i, 'pub ' || i, 'secret ' || i from generate_series(1, 3) as s (i);

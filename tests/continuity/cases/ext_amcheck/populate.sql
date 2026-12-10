-- ext_amcheck populate: 2000 rows with md5-derived (deterministic, well
-- shuffled) names so the text indexes have real ordering work to do.
insert into ts_ext_amcheck.items (id, name, tag)
select i, md5(i::text), 'tag' || (i % 10) || '-' || md5((i * 7)::text)
  from generate_series(1, 2000) as s (i);

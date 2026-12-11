-- ext_pg_jsonschema populate: documents the CHECK constraint accepts.
insert into ts_ext_pg_jsonschema.events (id, payload) values
  (1, '{"kind": "click", "count": 0}'),
  (2, '{"kind": "view", "count": 12, "tags": ["a", "b"]}'),
  (3, '{"kind": "view", "count": 7, "tags": []}');

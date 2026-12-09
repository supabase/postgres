-- migrate:up
-- Allow PostgREST (connecting as authenticator) to apply plan_filter settings
-- configured on the roles it switches to (e.g. anon). These GUCs are PGC_SUSET,
-- so without these grants PostgREST silently skips them.
grant set on parameter plan_filter.statement_cost_limit to authenticator;
grant set on parameter plan_filter.filter_select_only to authenticator;

-- migrate:down

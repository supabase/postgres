begin;
do $_$
begin
  create extension if not exists pgrouting with schema "extensions" cascade;
end
$_$;
rollback;

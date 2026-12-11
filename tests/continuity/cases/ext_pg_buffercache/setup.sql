-- ext_pg_buffercache setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists pg_buffercache schema extensions;

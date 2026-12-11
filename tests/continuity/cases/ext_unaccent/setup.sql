-- ext_unaccent setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists unaccent schema extensions;

-- ext_insert_username setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists insert_username schema extensions;

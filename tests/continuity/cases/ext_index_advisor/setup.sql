-- ext_index_advisor setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists hypopg schema extensions;
create extension if not exists index_advisor schema extensions;

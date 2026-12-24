-- ext_tsm_system_time setup: the extension is environment, installed here so a driver can
-- pre-install an older version first. exercise.sql assumes it exists.
create extension if not exists tsm_system_time schema extensions;

{
  pkgs,
  lib,
  config,
  self,
  system,
  ...
}:
let
  cfg = config.supabase.services.gotrue;
in
{
  # TODO: actually open the ports it needs with ufw

  options = {
    supabase.services.gotrue = {
      enable = lib.mkEnableOption "Supabase (gotrue) authentication service";
    };
  };

  config = lib.mkIf cfg.enable {
    services.auth = {
      enable = true;
      package = self.inputs.gotrue.packages.${system}.default;
      # peer auth over the unix socket, see pg_ident
      settings = {
        DB_HOST = "/run/postgresql";
        DB_PASSWORD = "";
        GOTRUE_DB_PASSWORD = "";
        DATABASE_URL = "postgres://supabase_auth_admin@%2Frun%2Fpostgresql:5432/postgres";
      };
    };

    supabase.services.postgres = {
      initialScript = lib.mkForce (
        pkgs.writeText "init-postgres-for-gotrue" ''
          CREATE USER supabase_admin LOGIN CREATEROLE CREATEDB REPLICATION BYPASSRLS;

          -- Supabase super admin
          CREATE USER supabase_auth_admin NOINHERIT CREATEROLE LOGIN NOREPLICATION;
          CREATE SCHEMA IF NOT EXISTS auth AUTHORIZATION supabase_auth_admin;
          GRANT CREATE ON DATABASE postgres TO supabase_auth_admin;
          ALTER USER supabase_auth_admin SET search_path = 'auth';

          -- FIXME: gotrue service needs a postgres role
          create role postgres superuser login; alter database postgres owner to postgres;
        ''
      );
    };

    systemd.services.gotrue = {
      after = lib.mkForce [ "postgresql-setup.service" ];
      wantedBy = lib.mkForce [
        "system-manager.target"
      ];
    };
    services.userborn.enable = true;

    # TODO: gotrue-optimizations unit and generated env, supabase-admin-api is not a module yet
  };
}

{
  lib,
  pkgs,
  nixosModulesPath,
  system,
  self,
  config,
  ...
}:
let
  cfg = config.supabase.services.pgbouncer;

  # Appends the %include lines that the nixpkgs module cannot express.
  settingsFormat = pkgs.formats.ini { };
  baseConfig = settingsFormat.generate "pgbouncer.ini" (
    lib.filterAttrsRecursive (_: v: v != null) config.services.pgbouncer.settings
  );
  includes = [
    "/etc/pgbouncer-custom/generated-optimizations.ini"
    "/etc/pgbouncer-custom/custom-overrides.ini"
    "/etc/pgbouncer-custom/ssl-config.ini"
  ];
  finalConfig = pkgs.runCommand "pgbouncer.ini" { } ''
    cat ${baseConfig} > $out
    printf '\n${lib.concatMapStringsSep "\\n" (f: "%%include ${f}") includes}\n' >> $out
  '';
in
{
  # Port 6543 is opened by the UFW task in ansible/tasks/finalize-ami.yml.
  imports = map (path: nixosModulesPath + path) [
    "/services/databases/pgbouncer.nix"
  ];

  options = {
    supabase.services.pgbouncer = {
      enable = lib.mkEnableOption "Whether to enable PostgreSQL connection pooler.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.userborn.enable = true;

    users.groups.postgres = { };
    users.groups.ssl-cert = { };
    # Same groups as the old image: postgres socket and TLS key access.
    users.users.pgbouncer.extraGroups = [
      "postgres"
      "ssl-cert"
    ];

    services.pgbouncer = {
      enable = true;
      package = self.packages.${system}.pgbouncer;
      openFilesLimit = 65536;
      settings = {
        databases."*" = "host=localhost auth_user=pgbouncer";
        pgbouncer = {
          pidfile = "/var/run/pgbouncer/pgbouncer.pid";
          listen_addr = "*";
          listen_port = 6543;
          unix_socket_dir = "/tmp";
          auth_type = "scram-sha-256";
          auth_file = "/etc/pgbouncer/userlist.txt";
          auth_query = "SELECT * FROM pgbouncer.get_auth($1)";
          auth_dbname = "postgres";
          admin_users = "pgbouncer";
          stats_users = "pgbouncer";
          pool_mode = "transaction";
          ignore_startup_parameters = "extra_float_digits";
          default_pool_size = 15;
        };
      };
      user = "pgbouncer";
      group = "pgbouncer";
    };

    environment.etc."pgbouncer/pgbouncer.ini".source = lib.mkForce finalConfig;

    systemd.services.pgbouncer = {
      wantedBy = lib.mkForce [
        "system-manager.target"
      ];
      reloadTriggers = lib.mkForce [ finalConfig ];
      # That unit exists only on internal images, so no Requires.
      after = [ "database-optimizations.service" ];
    };

    # adminapi rewrites these files, so "f" keeps them real and never overwrites them.
    systemd.tmpfiles.rules = [
      "d /etc/pgbouncer-custom                             0775 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer/userlist.txt                       0600 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/custom-overrides.ini        0664 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/generated-optimizations.ini 0664 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/ssl-config.ini              0664 pgbouncer pgbouncer - client_tls_sslmode = allow\\n"
    ];
  };
}

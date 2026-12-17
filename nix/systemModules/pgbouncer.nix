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

  # Same rendering as the nixpkgs module, so that we can append the %include
  # lines it cannot express. The included files are owned by adminapi and the
  # database optimizations, and are loaded after the static settings.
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
  imports = [
    # The nixpkgs module only touches the firewall when openFirewall is set.
    # Port 6543 is opened by the "UFW - Allow PgBouncer connections" task in
    # ansible/tasks/finalize-ami.yml.
    ./dummy-firewall.nix
  ]
  ++ map (path: nixosModulesPath + path) [
    "/services/databases/pgbouncer.nix"
  ];

  options = {
    supabase.services.pgbouncer = {
      enable = lib.mkEnableOption "Whether to enable PostgreSQL connection pooler.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.userborn.enable = true;

    # Shared with the postgres module, the empty definitions merge.
    users.groups.postgres = { };
    users.groups.ssl-cert = { };
    # The old image added pgbouncer to these groups: postgres for the unix
    # socket, ssl-cert to read the TLS key.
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
      user = "pgbouncer"; # n.b. this is the nixpkgs default, but since everything depends on it ...
      group = "pgbouncer"; # ... we might as well be explicit here!
    };

    environment.etc."pgbouncer/pgbouncer.ini".source = lib.mkForce finalConfig;

    systemd.services.pgbouncer = {
      wantedBy = lib.mkForce [
        "system-manager.target"
      ];
      reloadTriggers = lib.mkForce [ finalConfig ];
      # The generated tuning file is written by this unit on internal images.
      # Only order after it: the unit does not exist elsewhere, so no Requires.
      after = [ "database-optimizations.service" ];
    };

    # adminapi rewrites the files in /etc/pgbouncer-custom, so they must be
    # real, group-writable files. "f" creates them when missing and never
    # overwrites existing content, so reruns and reboots keep adminapi edits.
    systemd.tmpfiles.rules = [
      "d /etc/pgbouncer-custom                             0775 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer/userlist.txt                       0600 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/custom-overrides.ini        0664 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/generated-optimizations.ini 0664 pgbouncer pgbouncer - -"
      "f /etc/pgbouncer-custom/ssl-config.ini              0664 pgbouncer pgbouncer - client_tls_sslmode = allow\\n"
    ];
  };
}

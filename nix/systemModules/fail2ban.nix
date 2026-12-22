{
  lib,
  pkgs,
  nixosModulesPath,
  config,
  ...
}:
let
  cfg = config.supabase.services.fail2ban;
  cloudflareIgnoreIps = [
    "104.30.172.213/32"
    "104.30.172.214/32"
    "104.30.172.215/32"
    "104.30.172.216/32"
    "104.30.172.217/32"
    "104.30.172.218/32"
    "104.30.172.220/32"
    "104.30.179.65/32"
    "104.30.179.66/32"
    "104.30.179.67/32"
    "104.30.179.68/32"
    "104.30.179.69/32"
    "2a09:bac0:1000:150c::/64"
    "2a09:bac0:1000:150d::/64"
    "2a09:bac0:1000:150e::/64"
    "2a09:bac0:1000:150f::/64"
    "2a09:bac0:1000:1510::/64"
    "2a09:bac0:1000:1511::/64"
    "2a09:bac0:1000:1512::/64"
    "2a09:bac0:1000:1513::/64"
    "2a09:bac0:1001:60a::/64"
    "2a09:bac0:1001:60b::/64"
    "2a09:bac0:1001:60c::/64"
    "2a09:bac0:1001:60d::/64"
  ];
  fail2banPackage = config.services.fail2ban.package;

  postgresqlFilter = pkgs.writeText "postgresql.conf" ''
    [Definition]
    failregex = ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user.*$
                ^.*no pg_hba\.conf entry for host "<HOST>",.*$
    ignoreregex = ^.*,.*,.*,.*,"127\.0\.0\.1.*password authentication failed for user.*$
                  ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user ""supabase_admin".*$
                  ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user ""supabase_auth_admin".*$
                  ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user ""supabase_storage_admin".*$
                  ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user ""authenticator".*$
                  ^.*,.*,.*,.*,"<HOST>:.*password authentication failed for user ""pgbouncer".*$
  '';

  pgbouncerFilter = pkgs.writeText "pgbouncer.conf" ''
    [Init]
    maxlines = 3

    [Definition]
    failregex = ^.+@<HOST>:.+password authentication failed$
                ^.+@<HOST>:.+pooler error: no such user$
                ^.+@<HOST>:.+registered new auto-database.*\n.*\n.*server login failed: FATAL database ".+" does not exist.*$
                ^.*no pg_hba\.conf entry for host "<HOST>",.*$
    ignoreregex = ^.*,.*,.*,.*,"127\.0\.0\.1.*password authentication failed for user.*$
    journalmatch = _SYSTEMD_UNIT=pgbouncer.service
  '';

  filterDir = pkgs.runCommand "fail2ban-filter.d" { } ''
    mkdir -p $out
    cp -r ${fail2banPackage}/etc/fail2ban/filter.d/. $out/
    chmod -R u+w $out
    cp ${postgresqlFilter} $out/postgresql.conf
    cp ${pgbouncerFilter} $out/pgbouncer.conf
  '';
in
{
  imports = [
    # Stub for the options sshd.nix declares; the real module breaks on `users` (FIXME: userborn, system-manager#266)
    ./dummy-sshd.nix
  ]
  ++ map (path: nixosModulesPath + path) [
    "/services/security/fail2ban.nix"
  ];

  options = {
    supabase.services.fail2ban = {
      enable = lib.mkEnableOption "Fail2Ban";
    };
  };

  config = lib.mkIf cfg.enable {
    services.fail2ban = {
      enable = true;
      bantime = "3600";
      packageFirewall = pkgs.nftables;
      banaction = "nftables-multiport";
      banaction-allports = "nftables-allports";
      ignoreIP = cloudflareIgnoreIps;
      jails = {
        sshd = {
          settings = {
            enabled = true;
            backend = "systemd";
            mode = "aggressive";
          };
        };
        pgbouncer = {
          settings = {
            enabled = true;
            port = "6543";
            protocol = "tcp";
            filter = "pgbouncer";
            backend = "systemd[journalflags=1]";
            maxretry = 3;
          };
        };
      };
    };

    environment.etc = {
      # system-manager cannot expand the nixpkgs *.conf globs, so provide whole directories
      # The platform init script expects this file to exist, as before
      "fail2ban/jail.d/postgresql.conf".text = ''
        [postgresql]
        enabled = true
        port    = 5432
        protocol = tcp
        filter = postgresql
        logpath = /var/log/postgresql/auth-failures.csv
        maxretry = 3
        ignoreip = 192.168.0.0/16 172.17.1.0/20
        backend = auto
      '';
      "fail2ban/filter.d".source = lib.mkForce filterDir;
      "fail2ban/action.d".source = lib.mkForce "${fail2banPackage}/etc/fail2ban/action.d";
    };

    systemd.services.fail2ban = {
      wantedBy = lib.mkForce [
        "system-manager.target"
      ];
      # nftables.service comes from the host OS
      after = [ "nftables.service" ];
      wants = [ "nftables.service" ];
      # The socket appears shortly after start, hence the sleep
      serviceConfig = {
        # nixpkgs reads these via systemd.packages, which system-manager lacks
        Type = "simple";
        ExecStart = "${fail2banPackage}/bin/fail2ban-server -xf start";
        ExecStop = "${fail2banPackage}/bin/fail2ban-client stop";
        ExecReload = "${fail2banPackage}/bin/fail2ban-client reload";
        PIDFile = "/run/fail2ban/fail2ban.pid";
        Restart = "on-failure";
        RestartPreventExitStatus = "0 255";
        ExecStartPost = [
          "/bin/bash -c \"sleep 5 && chmod g+w /run/fail2ban/fail2ban.sock\""
        ];
      };
    };
  };
}

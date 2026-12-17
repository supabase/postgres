{
  lib,
  nixosModulesPath,
  config,
  ...
}:
let
  cfg = config.supabase.services.fail2ban;
  # Cloudflare WARP ranges used by Supabase, never ban them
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
in
{
  imports = [
    # We use a dummmy sshd module to workaround this error when importing "/services/networking/ssh/sshd.nix":
    #   error: The option `users' in module `/nix/store/...-source/nix/modules'
    #   would be a parent of the following options, but its type `attribute set' does not support nested options.
    #   - option(s) with prefix `users.users' in module `/nix/store/...-source/nixos/modules/services/networking/ssh/sshd.nix'
    # FIXME: it would be better to rely on userborn in system-manager:
    # https://github.com/numtide/system-manager/pull/266
    ./dummy-sshd.nix
  ]
  ++ map (path: nixosModulesPath + path) [
    # "/config/console.nix"
    # "/config/shells-environment.nix"
    # "/config/system-path.nix"
    # "/programs/i3lock.nix"
    # "/programs/ssh.nix"
    # "/security/pam.nix"
    # "/services/networking/firewall.nix"
    # "/services/networking/ssh/sshd.nix"
    "/services/security/fail2ban.nix"
    # "/system/boot/kernel.nix" # ERROR: The option `boot' in module `/nix/store/...-source/nix/modules/upstream/nixpkgs'
    # would be a parent of the following options, but its type `raw value' does not support nested options.
  ];

  options = {
    supabase.services.fail2ban = {
      enable = lib.mkEnableOption "Fail2Ban";
    };
  };

  config = lib.mkIf cfg.enable {
    supabase.services.fail2ban = {
      # enable = true; # TODO: don't use nixpkgs fail2ban
      bantime = "3600";
      jails = {
        # Read sshd logs from journald, and match more failure patterns
        sshd = {
          settings = {
            enabled = true;
            backend = "systemd";
            mode = "aggressive";
          };
        };
        postgresql = {
          settings = {
            enabled = true;
            port = "5432";
            protocol = "tcp";
            filter = "postgresql";
            logpath = "/var/log/postgresql/auth-failures.csv";
            maxretry = 3;
            ignoreip = "192.168.0.0/16 172.17.1.0/20";
            backend = "auto";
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
      # TODO: extraPackages = [ pkgs.nftables ];
    };

    environment.etc = {
      "fail2ban/jail.local".text = ''
        [DEFAULT]
        banaction = nftables-multiport
        banaction_allports = nftables-allports

        # ignore loopback local host and Cloudflare Supabase IP range
        ignoreip = 127.0.0.1/8 ::1
                   ${lib.concatStringsSep "\n                   " cloudflareIgnoreIps}
      '';

      "fail2ban/filter.d/postgresql.conf".text = ''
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

      "fail2ban/filter.d/pgbouncer.conf".text = ''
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
    };

    systemd.services.fail2ban = {
      wantedBy = lib.mkForce [
        "system-manager.target"
      ];
      # The nftables ban actions need the nftables service to be up first.
      # nftables.service is provided by the host OS, not by system-manager.
      after = [ "nftables.service" ];
      wants = [ "nftables.service" ];
      # Let the group access the fail2ban socket (fail2ban-client without root).
      # The socket is created shortly after the daemon starts, hence the sleep.
      serviceConfig.ExecStartPost = [
        "/bin/bash -c \"sleep 5 && chmod g+w /run/fail2ban/fail2ban.sock\""
      ];
    };
  };
}

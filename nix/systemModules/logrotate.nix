{
  lib,
  config,
  ...
}:
let
  cfg = config.supabase.services.logrotate;

  # Single source of truth: the same files ansible used to copy in finalize-ami.yml.
  confDir = ../../ansible/files/logrotate_config;
  confFiles = [
    "logrotate-postgres.conf"
    "logrotate-postgres-auth.conf"
    "logrotate-postgres-csv.conf"
    "logrotate-walg.conf"
    "logrotate-pgbackrest.conf"
  ];
in
{
  options = {
    supabase.services.logrotate = {
      enable = lib.mkEnableOption "Supabase logrotate configuration and 5 minute timer";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.etc = lib.genAttrs (map (f: "logrotate.d/${f}") confFiles) (name: {
      source = confDir + "/${lib.removePrefix "logrotate.d/" name}";
      user = "root";
      group = "root";
      mode = "0644";
    });

    systemd.timers.logrotate = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*:0/5";
        Persistent = true;
      };
    };
  };
}

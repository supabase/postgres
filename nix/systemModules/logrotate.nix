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
      enable = lib.mkEnableOption "Supabase logrotate configuration and 5 minute timer drop-in";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.etc =
      # Same owner and mode as the files ansible used to copy in finalize-ami.yml.
      lib.genAttrs (map (f: "logrotate.d/${f}") confFiles) (name: {
        source = confDir + "/${lib.removePrefix "logrotate.d/" name}";
        user = "root";
        group = "root";
        mode = "0700";
      })
      // {
        # Drop-in over the logrotate.timer shipped by the Ubuntu logrotate package,
        # as before. It deliberately does not reset OnCalendar, matching the image
        # built by ansible, which added this schedule next to the distro one.
        "systemd/system/logrotate.timer.d/override.conf" = {
          text = ''
            [Timer]
            OnCalendar=*:0/5
          '';
          user = "root";
          group = "root";
          mode = "0644";
        };
      };
  };
}

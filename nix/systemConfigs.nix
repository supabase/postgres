{ self, inputs, ... }:
let
  mkModules = system: [
    self.systemModules.logrotate
    {
      nixpkgs.hostPlatform = system;
      # userborn is on by default and would rewrite /etc/passwd (root and nobody
      # shells point into /run/system-manager, which only exists after boot).
      # Users are managed by ansible and the base image, not by system-manager.
      services.userborn.enable = false;
      supabase.services.logrotate.enable = true;
    }
  ];

  systems = [
    "aarch64-linux"
    "x86_64-linux"
  ];

  mkSystemConfig = system: {
    name = system;
    value.default = inputs.system-manager.lib.makeSystemConfig {
      modules = mkModules system;
      extraSpecialArgs = {
        inherit self system;
      };
    };
  };
in
{
  flake.systemConfigs = builtins.listToAttrs (map mkSystemConfig systems);
}

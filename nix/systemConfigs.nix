{ self, inputs, ... }:
let
  mkModules = system: [
    self.systemModules.logrotate
    {
      nixpkgs.hostPlatform = system;
      # userborn would point root and nobody shells into /run/system-manager
      services.userborn.enable = false;
      # the image owns /etc/nix/nix.conf
      nix.enable = false;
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
  flake.lib.systemManagerModules = mkModules;

  flake.systemConfigs = builtins.listToAttrs (map mkSystemConfig systems);
}

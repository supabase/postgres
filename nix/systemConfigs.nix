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
      # The image installs nix itself and owns /etc/nix/nix.conf; system-manager would
      # otherwise try to link its own and fail on the existing file.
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
  # Exposed so the container test can add test-only packages to the same modules.
  flake.lib.systemManagerModules = mkModules;

  flake.systemConfigs = builtins.listToAttrs (map mkSystemConfig systems);
}

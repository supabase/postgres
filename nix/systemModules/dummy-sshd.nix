{ lib, ... }:
{
  options = {
    services.openssh.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    services.openssh.settings.LogLevel = lib.mkOption {
      type = lib.types.str;
    };

    networking.firewall.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    networking.nftables.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
  };
}

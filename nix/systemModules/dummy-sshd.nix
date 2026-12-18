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

    # Read by the nixpkgs fail2ban module for a warning. The firewall is managed
    # by the host OS (nftables), not by system-manager.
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

# FIXME: nix run .#check-system-manager
# warning: Git tree '/data/yvan/wip/postgres' is dirty
# error:
#        … while evaluating 'strict' to select 'drvPath' on it
#          at /builtin/derivation.nix:1:552:
#        … while calling the 'derivationStrict' builtin
#          at /builtin/derivation.nix:1:208:
#        (stack trace truncated; use '--show-trace' to show the full trace)

#        error: The option `services.openssh.settings.LogLevel' does not exist. Definition values:
#        - In `/nix/store/8cpqym71jjq5frp06ypjsj1iwi3l0fln-source/nixos/modules/services/security/fail2ban.nix':
#            {
#              _type = "if";
#              condition = false;
#              content = {
#                _type = "override";
#            ...

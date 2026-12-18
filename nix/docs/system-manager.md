# System manager

[system-manager](https://github.com/numtide/system-manager) provides declarative, Nix-based system configuration management for non-NixOS Linux systems.
It replaces imperative service setup with reproducible Nix module definitions, bringing NixOS-style service management to the AMI build without requiring a full NixOS installation.

## How it fits into the AMI build pipeline

CI builds the system-manager config for each architecture (`self.systemConfigs.<system>.default`) and records its store path as `system-manager-config` in `nix-store-paths-<version>.json`, next to `postgres-env` and `site-env`.
In stage 2, `ansible/tasks/setup-system-manager.yml` fetches that store path from the binary cache and runs its `bin/activate`.
Nothing is evaluated or built on the image.

## Nix configuration walkthrough

- `flake.nix` declares the `system-manager` input (nixpkgs follows ours) and imports `nix/systemModules` and `nix/systemConfigs.nix`.
- `nix/systemConfigs.nix` calls `system-manager.lib.makeSystemConfig` for `aarch64-linux` and `x86_64-linux`. `mkModules` lists the enabled modules.
- `nix/systemModules/default.nix` registers modules under `flake.systemModules`.
- `nix/systemModules/logrotate.nix` installs the files from `ansible/files/logrotate_config/` into `/etc/logrotate.d` (mode 0700, root, as ansible did) and adds a `logrotate.timer.d/override.conf` drop-in with `OnCalendar=*:0/5` over the distro timer.
  The ansible files stay the single source of truth.
- `nix/packages/postgres-env.nix` exposes the config store path to packer through `nix_store_paths`.

## Adding a new system module

To add a new system module:

1. Create a new `.nix` file under `nix/systemModules/`, for example `nix/systemModules/my-service.nix`.
   The module is a standard NixOS-style module with options and config:

   ```nix
   {
     lib,
     config,
     ...
   }:
   let
     cfg = config.supabase.services.my-service;
   in
   {
     options = {
       supabase.services.my-service = {
         enable = lib.mkEnableOption "Whether to enable the my-service systemd service.";
       };
     };

     config = lib.mkIf cfg.enable {
       # systemd units, environment.etc entries, etc.
     };
   }
   ```

2. Register the module in `nix/systemModules/default.nix` by adding it to the `systemModules` attribute set:

   ```nix
   systemModules = {
     my-service = ./my-service.nix;
   };
   ```

3. Include and enable the module in `nix/systemConfigs.nix` by adding it to the `mkModules` list and setting the enable option:

   ```nix
   mkModules = system: [
     self.systemModules.my-service
     ({
       supabase.services.my-service.enable = true;
       nixpkgs.hostPlatform = system;
     })
   ];
   ```

4. Add a test assertion to the test script in `nix/systemModules/tests/default.nix` (see below).

## Testing

### Container tests

Tests are defined in `nix/systemModules/tests/default.nix` using `system-manager.lib.containerTest.makeContainerTest`.
This creates a lightweight container-based NixOS test that validates the system configuration:

```nix
check-system-manager =
  let
    toplevel = self.systemConfigs.${pkgs.system}.default;
  in
  inputs.system-manager.lib.containerTest.makeContainerTest {
    hostPkgs = pkgs;
    name = "check-system-manager";
    inherit toplevel;
    testScript = ''
      start_all()

      machine.wait_for_unit("multi-user.target")

      machine.activate()
      machine.wait_for_unit("system-manager.target")

      with subtest("Verify logrotate timer drop-in"):
          assert machine.file("/etc/systemd/system/logrotate.timer.d/override.conf").exists, "drop-in should exist"
    '';
  };
```

The test script starts the container, waits for systemd to reach `multi-user.target`, activates the system-manager configuration, then verifies that managed services are running.
When adding a new module, extend the `testScript` with an additional `subtest` block that asserts the new service is running.

### Running tests locally

Run the system-manager check locally with:

```bash
nix build .#checks.x86_64-linux.check-system-manager -L
```

The `-L` flag streams build logs for visibility.
These checks only run on Linux (gated by `lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux`).

## CI integration

The `check-system-manager` derivation is part of the flake's `checks` output, so it runs automatically in the `nix-build-checks-*` jobs alongside all other checks.

## Runtime effects

After the config is activated, managed software is available under `/run/system-manager/sw/`.
That directory only exists once the system-manager services have run at boot, so nothing persistent (such as a login shell in `/etc/passwd`) may point into it.

`services.userborn` is disabled in `nix/systemConfigs.nix`.
Left on, it rewrites `/etc/passwd` and moves the root and nobody shells into `/run/system-manager/sw/bin`, which breaks the `supascan` user baselines and leaves root without a shell until the services start.
Users stay managed by ansible and the base image.

When adding services, check the `supascan` baselines in `audit-specs/baselines/` for service users and file paths that change.

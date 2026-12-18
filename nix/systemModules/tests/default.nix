{ self, inputs, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      ...
    }:
    {
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        check-system-manager =
          let
            # Same modules as the image, plus logrotate itself: on the image it comes from
            # the Ubuntu package, which the container does not have.
            toplevel = inputs.system-manager.lib.makeSystemConfig {
              modules = self.lib.systemManagerModules pkgs.stdenv.hostPlatform.system ++ [
                { environment.systemPackages = [ pkgs.logrotate ]; }
              ];
              extraSpecialArgs = {
                inherit self;
                system = pkgs.stdenv.hostPlatform.system;
              };
            };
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
                  f = machine.file("/etc/systemd/system/logrotate.timer.d/override.conf")
                  assert f.exists, "timer drop-in should exist"
                  assert f.user == "root" and f.group == "root", "timer drop-in should be owned by root"
                  assert f.mode == 0o644, f"timer drop-in should have mode 644 but has {oct(f.mode)}"
                  machine.succeed("grep -Fx 'OnCalendar=*:0/5' /etc/systemd/system/logrotate.timer.d/override.conf")

              with subtest("Verify logrotate configuration"):
                  for fname in [
                      "/etc/logrotate.d/logrotate-postgres-auth.conf",
                      "/etc/logrotate.d/logrotate-postgres-csv.conf",
                      "/etc/logrotate.d/logrotate-postgres.conf",
                      "/etc/logrotate.d/logrotate-walg.conf",
                      "/etc/logrotate.d/logrotate-pgbackrest.conf",
                  ]:
                      f = machine.file(fname)
                      assert f.exists, f"{fname} should exist"
                      assert f.is_file, f"{fname} should be a regular file"
                      assert f.user == "root", f"{fname} should be owned by root but is owned by {f.user}"
                      assert f.group == "root", f"{fname} should be owned by root group but is owned by {f.group}"
                      assert f.mode == 0o700, f"{fname} should have permissions 700 but has {oct(f.mode)}"
                  # logrotate-pgbackrest.conf creates files as pgbackrest:postgres, which exist on the image
                  machine.succeed("groupadd -f postgres && useradd --system --gid postgres pgbackrest || true")
                  result = machine.run("/run/system-manager/sw/bin/logrotate --debug /etc/logrotate.conf 2>&1")
                  output = result.stdout.strip()
                  assert result.rc == 0, f"Failed to run logrotate in debug mode: {output}"
                  assert "error" not in output.lower(), f"logrotate debug output should not contain 'error' but it contains: {output}"
            '';
          };
      };
    };
}

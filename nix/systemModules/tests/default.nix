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

              with subtest("Verify logrotate service"):
                  timer = machine.service("logrotate.timer")
                  assert timer.is_running, "logrotate should be running"
                  assert timer.is_enabled, "logrotate should be enabled"

              with subtest("Verify logrotate timer schedule"):
                  result = machine.run("systemctl list-timers --all --no-legend logrotate.timer")
                  assert result.rc == 0, "Failed to list logrotate.timer"
                  output = result.stdout.strip()
                  assert output, "logrotate.timer should be listed"
                  assert "logrotate.timer" in output, "logrotate.timer should be in the list of timers"
                  calendar = machine.run("systemctl show logrotate.timer -p TimersCalendar").stdout
                  # systemd normalises *:0/5 to *-*-* *:00/5:00
                  assert "*:00/5:00" in calendar, f"logrotate.timer should run every 5 minutes: {calendar}"

              with subtest("Start logrotate service"):
                  machine.systemctl("start logrotate.service")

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
                      assert f.mode == 0o644, f"{fname} should have permissions 644 but has {oct(f.mode)}"
                  # logrotate-pgbackrest.conf creates files as pgbackrest:postgres, which exist on the image
                  machine.succeed("groupadd -f postgres && useradd --system --gid postgres pgbackrest || true")
                  result = machine.run("logrotate --debug /etc/logrotate.conf 2>&1")
                  output = result.stdout.strip()
                  assert result.rc == 0, f"Failed to run logrotate in debug mode: {output}"
                  assert "error" not in output.lower(), f"logrotate debug output should not contain 'error' but it contains: {output}"
            '';
          };
      };
    };
}

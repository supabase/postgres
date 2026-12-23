{
  lib,
  nushell,
  writers,
  writeShellScript,
}:

# Like writeShellApplication, but the script is Nushell.
# It builds on writers.writeNuBin and adds what writeShellApplication has:
# the runtimeInputs go on PATH, the build checks the script, and meta is merged in.
#
# The check is nu-check.
# It only finds syntax errors, so it is weaker than the shellcheck run that writeShellApplication does.
#
# A failing external command stops the script, even in the middle of a pipeline (pipefail, on by default since nu 0.111), like `set -e` and `pipefail` in Bash.
# The script says nothing when that happens, so the helper turns on display_errors.exit_code, which makes nu print an error for it.
{
  name,
  text,
  runtimeInputs ? [ ],
  meta ? { },
}:
assert lib.assertMsg (lib.versionAtLeast nushell.version "0.111.0")
  "writeNushellApplication needs nushell 0.111 or newer, where pipefail is on by default, but got ${nushell.version}";
(writers.writeNuBin name
  {
    check = writeShellScript "nu-check" ''
      exec ${lib.getExe nushell} --no-config-file --commands "nu-check --debug '$1'"
    '';
    makeWrapperArgs = lib.optionals (runtimeInputs != [ ]) [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath runtimeInputs)
    ];
  }
  ''
    # This only works at the top level of a script, so it goes first.
    $env.config.display_errors.exit_code = true
    ${text}
  ''
).overrideAttrs
  (old: {
    meta = old.meta // meta;
  })

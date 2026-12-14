{ writeNushellApplication, stdenv }:
writeNushellApplication {
  name = "show-commands";
  text = ''
    # nix flake show evaluates every output and fails on one that is not a derivation, so read just the app names.
    let apps = (nix eval --json ".#apps.${stdenv.hostPlatform.system}" --apply builtins.attrNames | from json)
    $apps | each { |name| echo $"Run this app with: nix run .#($name)" }
  '';
}

{
  runCommand,
  makeWrapper,
  nushell,
  stdenv,
}:
runCommand "show-commands"
  {
    nativeBuildInputs = [ makeWrapper ];
    buildInputs = [ nushell ];
  }
  ''
    mkdir -p $out/bin
    cat > $out/bin/show-commands << 'EOF'
    #!${nushell}/bin/nu
    # nix flake show evaluates every output and fails on one that is not a derivation, so read just the app names.
    let apps = (nix eval --json ".#apps.${stdenv.hostPlatform.system}" --apply builtins.attrNames | from json)
    $apps | each { |name| echo $"Run this app with: nix run .#($name)" }
    EOF
    chmod +x $out/bin/show-commands
    wrapProgram $out/bin/show-commands \
      --prefix PATH : ${nushell}/bin
  ''

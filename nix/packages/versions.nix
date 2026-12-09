{
  lib,
  runCommand,
  jq,
  supportedPostgresVersions,
  extsByFlavor,
}:
let
  versions = {
    postgres =
      lib.mapAttrs (_: pin: pin.version) supportedPostgresVersions.postgres
      // lib.mapAttrs' (
        major: pin: lib.nameValuePair "orioledb-${major}" pin.version
      ) supportedPostgresVersions.orioledb;
    extensions = lib.mapAttrs (
      _: exts:
      lib.mapAttrs (_: ext: lib.naturalSort (ext.versions or [ ext.version ])) (
        lib.filterAttrs (_: lib.isDerivation) exts
      )
    ) extsByFlavor;
  };
in
runCommand "versions.json" { nativeBuildInputs = [ jq ]; } ''
  jq . ${builtins.toFile "versions.json" (builtins.toJSON versions)} > $out
''

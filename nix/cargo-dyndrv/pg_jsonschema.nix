{
  callPackage,
  cargoDyndrv,
  fetchFromGitHub,
  postgresql,
  rust-bin,
}:
let
  mkDynamicPgrxExtension = callPackage ./mkDynamicPgrxExtension.nix { inherit rust-bin cargoDyndrv; };
  # Same pins as the latest entry in nix/ext/versions.json.
  version = "0.3.3";
in
mkDynamicPgrxExtension {
  pname = "pg_jsonschema";
  inherit version postgresql;
  # Not the 1.80.0 that nix/ext/versions.json pins for this release: with
  # rustc 1.80 cargo-dyndrv fails (rustc writes a temp dir into the read-only
  # output dir). The release tested here is 1.88.
  rustVersion = "1.88.0";
  pgrxVersion = "0.12.6";
  src = fetchFromGitHub {
    owner = "supabase";
    repo = "pg_jsonschema";
    rev = "v${version}";
    hash = "sha256-Au1mqatoFKVq9EzJrpu1FVq5a1kBb510sfC980mDlsU=";
  };
}

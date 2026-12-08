{
  lib,
  buildGo126Module,
  fetchFromGitHub,
}:
buildGo126Module (finalAttrs: {
  pname = "pgctld";
  # renovate: datasource=git-refs depName=multigres packageName=https://github.com/multigres/multigres currentValue=main depType=no-wait
  version = "67ea0a069274cdb66c244a6f47e9bc9756a5819d";
  src = fetchFromGitHub {
    owner = "multigres";
    repo = "multigres";
    rev = finalAttrs.version;
    hash = "sha256-X4+mD6WTH0OjcnAOHEBd9Z37MDsjwZidmMt0ndc7mGA=";
  };
  subPackages = [ "go/cmd/pgctld" ];
  env.CGO_ENABLED = "0";
  ldflags = [ ];
  # The Makefile copies pico CSS assets before go build; pgctld does not use web
  # templates so this is a no-op, but kept for safety in case of future imports.
  preBuild = ''
    cp external/pico/pico.* go/common/web/templates/css/ 2>/dev/null || true
  '';
  postInstall = ''
    sh "$src/tools/install-wal-commands.sh" "$out/bin"
  '';
  # Tests require a running PostgreSQL instance (integration tests); skip in sandbox.
  doCheck = false;
  vendorHash = "sha256-dervYpXqRy8OfrXxJcCT+6MARFmqxU5rw4w2uEf6nJI=";

  meta = {
    description = "PostgreSQL control daemon for Multigres cluster lifecycle management";
    mainProgram = "pgctld";
    license = lib.licenses.asl20;
    platforms = lib.platforms.unix;
  };
})

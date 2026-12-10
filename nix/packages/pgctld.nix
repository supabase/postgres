{
  lib,
  buildGo126Module,
  fetchFromGitHub,
}:
buildGo126Module (finalAttrs: {
  pname = "pgctld";
  # renovate: datasource=git-refs depName=multigres packageName=https://github.com/multigres/multigres currentValue=main depType=no-wait
  version = "99a7d1002bfb1ab8e4fe449505a24a53abc9e4e3";
  src = fetchFromGitHub {
    owner = "multigres";
    repo = "multigres";
    rev = finalAttrs.version;
    hash = "sha256-P08OD9roAxp2y8ossDh7Gai2aLmdrLs+Jae6zxerLw8=";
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

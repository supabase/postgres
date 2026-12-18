{
  lib,
  fetchurl,
  pgbouncer,
  systemdLibs,
}:

let
  # Renovate updates this tag, and the workflow refreshes the hash below.
  # The Git tags look like pgbouncer_1_25_1.
  # We keep the tag here and build the version from it.
  # renovate: datasource=github-tags depName=pgbouncer packageName=pgbouncer/pgbouncer versioning=regex:^pgbouncer_(?<major>\d+)_(?<minor>\d+)_(?<patch>\d+)$
  tag = "pgbouncer_1_26_2";
in
# nixpkgs lags our version, so take its recipe and only change the source.
# systemdLibs instead of systemd, like the PostgreSQL builder: we only need libsystemd.
(pgbouncer.override { systemd = systemdLibs; }).overrideAttrs (
  finalAttrs: prevAttrs: {
    version = lib.replaceStrings [ "_" ] [ "." ] (lib.removePrefix "pgbouncer_" tag);

    src = fetchurl {
      url = "https://www.pgbouncer.org/downloads/files/${finalAttrs.version}/pgbouncer-${finalAttrs.version}.tar.gz";
      hash = "sha256-vDxyQRYM2hZI00qJvqMXsqC+XbCidrQjK0qIDWA5Vtc=";
    };

    meta = prevAttrs.meta // {
      changelog = "https://github.com/pgbouncer/pgbouncer/releases/tag/${tag}";
    };
  }
)

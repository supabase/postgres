{
  lib,
  stdenv,
  curl,
  libkrb5,
  postgresql,
  python3,
  openssl,
  orioledb-src,
  orioledb-postgres-src,
}:

let
  major = postgresql.psqlSchema;

  # Get required postgres sha from orioledb .pgtags
  pgtagsLine = builtins.match "(.*\n)?${major}: *([^ \n]+).*" (
    builtins.readFile "${orioledb-src}/.pgtags"
  );
  forkCommit =
    if pgtagsLine == null then
      throw "orioledb-src/.pgtags has no entry for postgres ${major}"
    else
      builtins.elemAt pgtagsLine 1;

  # When orioledb-postgres-src is a GitHub input, it must be the commit
  # from orioledb's .pgtags. If it's a path input, assume we're doing
  # local development and build without a compatibility check.
  patchset =
    assert lib.assertMsg (!(orioledb-postgres-src ? rev) || orioledb-postgres-src.rev == forkCommit)
      "orioledb-src/.pgtags wants orioledb/postgres ${forkCommit} for postgres ${major}, but the orioledb-postgres-src input is ${orioledb-postgres-src.rev}";
    forkCommit;
in
stdenv.mkDerivation rec {
  pname = "orioledb";
  name = pname;
  src = lib.cleanSource orioledb-src;
  version = orioledb-src.shortRev or "from-src";
  buildInputs = [
    curl
    libkrb5
    postgresql
    python3
    openssl
  ];
  # orioledb's build checks this against .pgtags. The fork source has no
  # .git to read it from, so it is passed here.
  buildPhase = ''
    make USE_PGXS=1 ORIOLEDB_PATCHSET_VERSION=${patchset}
  '';
  separateDebugInfo = true;
  installPhase = ''
    runHook preInstall

    mkdir -p $out/{lib,share/postgresql/extension}

    # Copy the extension library
    cp orioledb${postgresql.dlSuffix} $out/lib/

    # Copy sql files from the sql directory
    cp sql/*.sql $out/share/postgresql/extension/

    # Copy control file
    cp orioledb.control $out/share/postgresql/extension/

    runHook postInstall
  '';
  doCheck = true;
  meta = with lib; {
    description = "orioledb";
    platforms = postgresql.meta.platforms;
    license = licenses.postgresql;
  };
}

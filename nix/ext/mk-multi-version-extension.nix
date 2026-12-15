# Builds an extension that ships several versions side by side.
#
# The result has three layers:
#
# 1. One derivation per version, from `build`.
#    It installs only files that belong to that version:
#    `lib/<library>-<version><dlSuffix>` and `share/postgresql/extension/<pname>--<version>.control`, plus any per-version SQL.
#    It must not depend on which version is the latest.
#    Then adding a new version does not rebuild the older ones.
#
# 2. The SQL upgrade scripts, built once.
#    Pick one way to make them:
#    - `installUpgradeScripts`: copies the upgrade scripts from the latest version's patched source into `$ext`.
#      By default it copies every <pname>--<version>.sql and <pname>--<from>--<to>.sql in `scriptDirs`, if there are any.
#      That also copies the install scripts of older versions that upstream keeps, for builds that do not install their own.
#      Give a shell snippet instead to copy them some other way, or false to skip this package.
#      `alignments` and `alignPatchReleases` add empty scripts between versions that share a schema.
#      This runs as a small derivation that compiles nothing.
#    - `synthesizeUpgrades`: turns each version's full install script into an upgrade script.
#      Each built version upgrades from the one before it, and every other release upgrades to the first built version after it.
#      This is for extensions whose SQL is only functions, such as pgrx extensions, which ship no upgrade scripts.
#      It needs every version's install script, so it runs when the env is assembled.
#    An extension whose build makes its own upgrade scripts installs them per version.
#    The default search then finds nothing, or the same files, which the env accepts.
#
# 3. The env that joins them.
#    It writes a default control file for each <name>--<latest>.control it finds, links each library to its latest version, and adds the switch_<pname>_version wrapper.
#    It depends on the latest version, but it only copies and links files, so rebuilding it is cheap.
#
# `installUpgradeScripts`, `postBuild` and `passthru` can also be functions.
# They then get { latestVersion, versions, versionsBuilt, allVersions, perVersion, numberOfVersionsBuilt, latestOnly }.
# `versions` lists every version for this PostgreSQL major, and `versionsBuilt` only the ones built here.
#
# See nix/ext/pgvector.nix for a simple C extension, nix/ext/pg_cron for renamed and aligned upgrade scripts, and nix/ext/pg_graphql for synthesized ones.
{
  lib,
  buildEnv,
  stdenvNoCC,
  makeWrapper,
  postgresql,
  switch-ext-version,
  latestOnly ? false,
}:
{
  # The extension name, as in its control file.
  # It is also the key in versions.json.
  pname,
  # The newest upstream release, kept in step with versions.json by check-upstream-version.nix.
  # Keep the '# renovate:' comment on the line above it.
  # Leave it null for an extension that Renovate does not track, or that runs its own check.
  upstreamLatestVersion ? null,
  # version: versionData: derivation.
  # versionData is this version's entry in versions.json.
  build,
  # name: versionData: bool, to skip versions that do not build here, such as on one platform.
  versionFilter ? _: _: true,
  # The version string an extension uses in its file names, if it differs from the versions.json key.
  extVersion ? lib.id,
  # The shared libraries to link to their latest version.
  # Use [ ] for an extension that is only SQL, or that links its libraries in postBuild.
  libraries ? [ pname ],
  # Check that every built version installed each library.
  checkLibraries ? true,
  # true to copy every <pname>--*.sql in the latest source into $ext,
  # a shell snippet that copies upgrade scripts from the latest source into $ext,
  # or false for no upgrade scripts package.
  # It is off by default when synthesizeUpgrades is set.
  installUpgradeScripts ? synthesizeUpgrades == null,
  # The source folders that installUpgradeScripts = true searches, without their subfolders.
  scriptDirs ? [
    "."
    "sql"
    "updates"
  ],
  # Run the latest version's build before installUpgradeScripts, for upgrade scripts that the build generates.
  # This builds the latest version a second time.
  upgradeScriptsNeedBuild ? false,
  # Empty upgrade scripts between versions with the same schema, as { from = to; }.
  alignments ? { },
  # Add an empty upgrade script to the latest version from every other release with the same major.minor.
  # Use it when upstream changes its SQL only on minor releases.
  alignPatchReleases ? false,
  # Make upgrade scripts from the full install scripts, as { preamble = "SQL to run first"; extraVersions = [ ... ]; }.
  # extraVersions lists versions a database may carry that versions.json does not, such as a name an old release recorded.
  synthesizeUpgrades ? null,
  # Add the switch_<pname>_version wrapper, with these extra makeWrapper arguments.
  switchWrapper ? true,
  switchWrapperArgs ? "",
  # More directories to link from the per-version builds, such as "/bin".
  extraPathsToLink ? [ ],
  # More packages to put in the env, such as an extension this one needs.
  extraPaths ? [ ],
  # A shell snippet that runs at the end of the env's postBuild.
  # $ext is the extension directory.
  postBuild ? "",
  passthru ? { },
  meta ? { },
}:
let
  hasUpgradeScripts = installUpgradeScripts != false;
  allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};
  supportedVersions = lib.filterAttrs (
    name: value:
    builtins.elem (lib.versions.major postgresql.version) value.postgresql && versionFilter name value
  ) allVersions;
  versions = lib.naturalSort (lib.attrNames supportedVersions);
  latestVersion = lib.last versions;
  latestExtVersion = extVersion latestVersion;
  versionsToUse =
    if latestOnly then
      { "${latestVersion}" = supportedVersions.${latestVersion}; }
    else
      supportedVersions;
  versionsBuilt = if latestOnly then [ latestVersion ] else versions;
  numberOfVersionsBuilt = builtins.length versionsBuilt;

  perVersion = lib.mapAttrs build versionsToUse;

  context = {
    inherit
      latestVersion
      versions
      versionsBuilt
      allVersions
      perVersion
      numberOfVersionsBuilt
      latestOnly
      ;
  };
  resolve = value: if lib.isFunction value then value context else value;

  # A database can carry an extversion this build never compiled, for example after pg_upgrade from a major that had other releases.
  # So add a script from every release in versions.json, not only the ones built for this major.
  # TODO: Use supportedVersions here once maintenance upgrades can move every PostgreSQL 15 database to a version that PostgreSQL 17 also builds.
  patchReleaseAlignments = lib.optionalAttrs alignPatchReleases (
    lib.genAttrs (lib.filter (
      v: v != latestVersion && lib.versions.majorMinor v == lib.versions.majorMinor latestVersion
    ) (lib.attrNames allVersions)) (_: latestVersion)
  );
  # An alignment that is set by hand wins over a generated one.
  allAlignments = patchReleaseAlignments // alignments;

  alignmentScripts = lib.concatStrings (
    lib.mapAttrsToList (from: to: ''
      echo '-- Alignment migration: ${from} and ${to} are schema-identical.' > $ext/${pname}--${from}--${to}.sql
    '') allAlignments
  );

  # The upgrade scripts come from the newest release's source, patched with that release's patches.
  # So when the release before it was patched, the newest one must say whether it still needs those patches.
  # The rehash tool copies them when it adds a release.
  releases = lib.naturalSort (lib.attrNames allVersions);
  newestRelease = lib.last releases;
  previousRelease = lib.elemAt releases (lib.length releases - 2);
  patchesDecided =
    lib.length releases < 2
    || !(allVersions.${previousRelease} ? patches)
    || allVersions.${newestRelease} ? patches;

  # Copy the extension's SQL scripts from the folders upstreams usually keep them in.
  # Only names with version numbers count, which leaves out test files and other extensions' scripts.
  # Two scripts with the same name in different folders would overwrite each other, so stop instead.
  # Finding none is fine.
  versionPattern = "[0-9][0-9.]*";
  findUpgradeScripts = ''
    dirs=()
    for dir in ${lib.escapeShellArgs scriptDirs}; do
      if [[ -d "$dir" ]]; then dirs+=("$dir"); fi
    done
    scripts=$(find "''${dirs[@]}" -maxdepth 1 -type f -regextype posix-extended \
      -regex '.*/${lib.escapeRegex pname}--${versionPattern}(--${versionPattern})?\.sql')
    # An extension whose builds install their own scripts may have none here.
    if [[ -z "$scripts" ]]; then
      echo "${pname}: found no ${pname} scripts in ${toString scriptDirs}"
    else
      duplicates=$(basename -a $scripts | sort | uniq -d)
      if [[ -n "$duplicates" ]]; then
        echo "${pname}: more than one script with the same name:" $duplicates >&2
        exit 1
      fi
      install -m644 -t $ext $scripts
    fi
  '';

  latest = perVersion.${latestVersion};
  upgradeScriptsInstallPhase = ''
    runHook preInstall
    ext=$out/share/postgresql/extension
    mkdir -p $ext
    ${if installUpgradeScripts == true then findUpgradeScripts else resolve installUpgradeScripts}
    ${alignmentScripts}
    runHook postInstall
  '';
  upgradeScripts =
    if upgradeScriptsNeedBuild then
      latest.overrideAttrs {
        pname = "${pname}-upgrade-scripts";
        outputs = [ "out" ];
        installPhase = upgradeScriptsInstallPhase;
      }
    else
      stdenvNoCC.mkDerivation {
        pname = "${pname}-upgrade-scripts";
        version = latestVersion;
        inherit (latest) src;
        patches = latest.patches or [ ];
        dontConfigure = true;
        dontBuild = true;
        installPhase = upgradeScriptsInstallPhase;
      };

  # Turn the full install scripts into upgrade scripts.
  # CREATE OR REPLACE lets an install script run over an older version's functions, and the preamble runs first.
  # This handles functions only; a change to a type or table needs a real upgrade script.
  synthesizeScript =
    let
      built = map extVersion versionsBuilt;
      # Each built version upgrades from the built version before it.
      chain = lib.zipListsWith (from: to: { inherit from to; }) built (lib.tail built);
      # A database can carry a version this build never compiled, for example after pg_upgrade from another major.
      # Each such version upgrades to the first built version after it.
      # extraVersions adds versions that a database may have recorded but versions.json does not list.
      others = lib.subtractLists built (
        lib.unique (map extVersion (lib.attrNames allVersions) ++ synthesizeUpgrades.extraVersions or [ ])
      );
      bridges = lib.concatMap (
        from:
        let
          to = lib.findFirst (v: builtins.compareVersions from v < 0) null built;
        in
        lib.optional (to != null) { inherit from to; }
      ) others;
    in
    ''
      for v in ${lib.escapeShellArgs built}; do
        script=$ext/${pname}--$v.sql
        echo "Editing $script"
        sed -i 's/CREATE[[:space:]]*FUNCTION/CREATE OR REPLACE FUNCTION/Ig' "$script"
        {
          printf '%s' ${lib.escapeShellArg (synthesizeUpgrades.preamble or "")}
          cat "$script"
        } > "$script.tmp" && mv "$script.tmp" "$script"
      done

      # Keep an upgrade script that a build already installed, such as a real one from upstream.
      ${lib.concatMapStrings (pair: ''
        if [[ ! -e $ext/${pname}--${pair.from}--${pair.to}.sql ]]; then
          cp $ext/${pname}--${pair.to}.sql $ext/${pname}--${pair.from}--${pair.to}.sql
        fi
      '') (chain ++ bridges)}
    '';
in
assert lib.assertMsg (
  hasUpgradeScripts || allAlignments == { }
) "${pname}: alignments and alignPatchReleases need installUpgradeScripts.";
assert lib.assertMsg (
  !hasUpgradeScripts || synthesizeUpgrades == null
) "${pname}: use installUpgradeScripts or synthesizeUpgrades, not both.";
assert lib.assertMsg patchesDecided ''
  ${pname}: versions.json gives ${previousRelease} these patches: ${
    lib.concatStringsSep ", " allVersions.${previousRelease}.patches or [ ]
  }.
  The newest release, ${newestRelease}, has no "patches" field.
  Its source also makes the upgrade scripts, so a fix in those patches would be lost.
  Add "patches" to ${newestRelease}: copy the ones it still needs, or use [ ] if upstream fixed them.'';
assert
  upstreamLatestVersion == null
  || import ./check-upstream-version.nix { inherit lib; } {
    inherit pname upstreamLatestVersion;
  };
buildEnv {
  name = pname;
  paths = lib.attrValues perVersion ++ lib.optional hasUpgradeScripts upgradeScripts ++ extraPaths;
  nativeBuildInputs = lib.optional switchWrapper makeWrapper;
  pathsToLink = [
    "/lib"
    "/share/postgresql/extension"
  ]
  ++ extraPathsToLink;

  postBuild = ''
    ext=$out/share/postgresql/extension

    ${lib.optionalString (synthesizeUpgrades != null) synthesizeScript}

    # Give each extension that installed a control file for the latest version a default control file.
    # The env holds a link to the per-version file, so replace it rather than write through it.
    # A build that forgets its control file is caught by the extension's tests, at CREATE EXTENSION.
    for c in $ext/*--${latestExtVersion}.control; do
      [[ -e "$c" ]] || continue
      name=$(basename "$c" --${latestExtVersion}.control)
      rm -f $ext/$name.control
      {
        echo "default_version = '${latestExtVersion}'"
        cat "$c"
      } > $ext/$name.control
    done

    ${lib.concatMapStrings (library: ''
      ln -sfn ${library}-${latestExtVersion}${postgresql.dlSuffix} $out/lib/${library}${postgresql.dlSuffix}
    '') libraries}

    ${lib.optionalString checkLibraries (
      lib.concatMapStrings (library: ''
        # Each built version plus the link above.
        (set -x
          test "$(ls -A $out/lib/${library}-*${postgresql.dlSuffix} $out/lib/${library}${postgresql.dlSuffix} | wc -l)" = "${
            toString (numberOfVersionsBuilt + 1)
          }"
        )
      '') libraries
    )}

    ${lib.optionalString switchWrapper ''
      makeWrapper ${lib.getExe switch-ext-version} $out/bin/switch_${pname}_version \
        --prefix EXT_WRAPPER : "$out" --prefix EXT_NAME : "${pname}" ${switchWrapperArgs}
    ''}

    ${resolve postBuild}

    # Drop lib/ when nothing was linked into it, as for an extension that is only SQL.
    rmdir --ignore-fail-on-non-empty $out/lib 2>/dev/null || true
  '';

  passthru = {
    inherit
      perVersion
      latestOnly
      pname
      switch-ext-version
      ;
    versions = versionsBuilt;
    numberOfVersions = numberOfVersionsBuilt;
    version =
      if latestOnly then
        latestVersion
      else
        "multi-" + lib.concatStringsSep "-" (map (v: lib.replaceStrings [ "." ] [ "-" ] v) versions);
  }
  // lib.optionalAttrs hasUpgradeScripts { inherit upgradeScripts; }
  // resolve passthru;

  inherit meta;
}

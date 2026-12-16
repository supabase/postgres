# Checks that an extension's `upstreamLatestVersion` matches the newest version in versions.json.
#
# Renovate bumps `upstreamLatestVersion` in the extension's .nix file when upstream tags a new release.
# The rehash tool (nix/tools/rehash) then adds that release to versions.json.
# Until both agree, this check fails and the extension does not evaluate.
# It also catches a version added to versions.json by hand without bumping `upstreamLatestVersion`.
#
# Use it as `assert import ./check-upstream-version.nix { inherit lib; } { inherit pname upstreamLatestVersion; };`.
{ lib }:
{
  pname,
  upstreamLatestVersion,
  # Only look at the entries for this PostgreSQL major.
  # Use it for an extension with a separate release line per major, like pgaudit.
  postgresql ? null,
}:
let
  allVersions = (builtins.fromJSON (builtins.readFile ./versions.json)).${pname};
  entries =
    if postgresql == null then
      allVersions
    else
      lib.filterAttrs (_: entry: builtins.elem postgresql entry.postgresql) allVersions;
  newest = lib.last (lib.naturalSort (builtins.attrNames entries));
  # Some extensions key an entry by its SQL version, like 2.8.
  # They keep the release they build, like 2.8.11, in `revision`.
  newestRelease = entries.${newest}.revision or newest;
  line = lib.optionalString (postgresql != null) " for PostgreSQL ${postgresql}";
in
lib.assertMsg (newestRelease == upstreamLatestVersion) ''
  ${pname}: upstreamLatestVersion${line} is ${upstreamLatestVersion}, but the newest version in nix/ext/versions.json is ${newestRelease}.
  If Renovate bumped upstreamLatestVersion, add the new version to versions.json with `BASE_REF=develop nix run .#rehash -- <the extension's .nix file>`.
  If you added a version to versions.json by hand, bump upstreamLatestVersion to match.
''

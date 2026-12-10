# Adds a new extension release to nix/ext/versions.json.
#
# Renovate bumps `upstreamLatestVersion` in an extension's .nix file when upstream tags a new release.
# This script reads that change from the PR's diff and adds a matching entry to versions.json.
# The new entry copies the entry of the release it replaces as the newest.
# That keeps its PostgreSQL majors, patches, and Rust version.
# Then the script fills in the source hash and, for pgrx extensions, the pgrx version.
# When the pgrx version changes, it also picks a Rust version that pgrx builds with.
#
# Run it from the repo root with the extension's .nix file, for example:
#   BASE_REF=develop add-ext-version nix/ext/pgvector.nix
# BASE_REF is the PR's base branch.
# The rehash tool runs it on Renovate PRs.

# Nu stops without a message when an external command fails, unless this is set.
$env.config.display_errors.exit_code = true

const VERSIONS_FILE = "nix/ext/versions.json"
const PGRX_VERSIONS_FILE = "nix/cargo-pgrx/versions.json"
const FAKE_HASH = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

# The extension a file defines, from its `pname = "...";` line.
# An extension's pname is also its key in versions.json.
def ext-name [file: string]: nothing -> string {
  let found = (open --raw $file | parse --regex '(?m)^\s*pname = "(?<name>[^"]+)";')
  if ($found | is-empty) {
    error make {msg: $"($file) has no pname line, so its extension is unknown"}
  }
  $found.0.name
}

# The upstreamLatestVersion lines the PR changed in a file, as {variable, old, new} records.
def version-changes [file: string]: nothing -> table {
  let diff = (^git diff -U0 $"origin/($env.BASE_REF)...HEAD" -- $file)
  let changed = (
    $diff
    | lines
    | parse --regex '^(?<sign>[-+])\s*(?<variable>upstreamLatestVersion\w*) = "(?<value>[^"]*)";'
  )
  let removed = ($changed | where sign == "-")
  $changed
  | where sign == "+"
  | each {|added|
    let old = ($removed | where variable == $added.variable)
    if ($old | is-empty) {
      error make {msg: $"($file): ($added.variable) was added, not changed, so there is no entry to copy"}
    }
    {variable: $added.variable, old: $old.0.value, new: $added.value}
  }
}

# The release an entry builds.
# Most entries are keyed by their release, like 0.8.2.
# Some are keyed by their SQL version, like 2.8, and keep the release, like 2.8.11, in `revision`.
def release-of [key: string, entry: record]: nothing -> string {
  $entry.revision? | default $key
}

# The key for a new release, given the entry it copies.
# An entry keyed by its SQL version gets a key with the same number of parts: 2.8.12 is keyed 2.8.
def key-for [source_key: string, source: record, release: string]: nothing -> string {
  if (release-of $source_key $source) == $source_key {
    $release
  } else {
    let parts = ($source_key | split row "." | length)
    $release | split row "." | first $parts | str join "."
  }
}

# Adds `new` to the extension's entries, as a copy of the entry for `old`.
# Returns the entries and the key of the new entry.
# The new entry goes right after the entry it copies, or replaces it when both have the same key.
def add-release [name: string, entries: record, old: string, new: string]: nothing -> record {
  let rows = ($entries | transpose key entry)

  let existing = ($rows | where {|row| (release-of $row.key $row.entry) == $new })
  if ($existing | is-not-empty) {
    print $"($name): ($new) is already in ($VERSIONS_FILE)"
    return {entries: $entries, key: null}
  }

  let sources = ($rows | where {|row| (release-of $row.key $row.entry) == $old })
  if ($sources | is-empty) {
    error make {msg: $"($name): no entry in ($VERSIONS_FILE) builds ($old), so there is nothing to copy"}
  }
  let source = $sources.0
  let key = (key-for $source.key $source.entry $new)
  if $key != $source.key and $key in ($rows | get key) {
    error make {msg: $"($name): ($VERSIONS_FILE) already has a ($key) entry that does not build ($old)"}
  }

  # `rev` and `revision` name the upstream tag or release.
  # Swap the old release for the new one in them, like v1.6.4 to v1.6.5.
  mut entry = ($source.entry | upsert hash $FAKE_HASH)
  for field in [rev revision] {
    if $field in ($entry | columns) {
      let value = ($entry | get $field)
      if not ($value | str contains $old) {
        error make {msg: $"($name): ($field) ($value) does not contain ($old), so it cannot be updated for ($new)"}
      }
      $entry = ($entry | upsert $field ($value | str replace $old $new))
    }
  }

  let new_entry = $entry
  let updated = (
    $rows
    | each {|row|
      if $row.key != $source.key {
        [$row]
      } else if $key == $source.key {
        [{key: $key, entry: $new_entry}]
      } else {
        [$row {key: $key, entry: $new_entry}]
      }
    }
    | flatten
    | reduce --fold {} {|row, acc| $acc | insert $row.key $row.entry }
  )
  print $"($name): added ($new) as ($key), copied from ($source.key)"
  {entries: $updated, key: $key}
}

# A Nix expression for the source of one version of an extension.
def src-expr [name: string, major: string, version: string]: nothing -> string {
  # A plain string with placeholders, because Nu would run the parentheses in an interpolated string.
  'let
  flake = builtins.getFlake (toString ./.);
  ext = flake.legacyPackages.${builtins.currentSystem}."psql_@major@".exts."@name@";
in
(builtins.head (builtins.filter (p: p.version == "@version@") (builtins.attrValues ext.perVersion))).src'
  | str replace "@major@" $major
  | str replace "@name@" $name
  | str replace "@version@" $version
}

# Fetches the source with the fake hash and returns the hash Nix says it got.
def source-hash [expr: string]: nothing -> string {
  let result = (^nix build --impure --no-link --expr $expr | complete)
  let got = ($result.stderr | parse --regex 'got:\s+(?<hash>sha256-\S+)')
  if ($got | is-empty) {
    print --stderr $result.stderr
    error make {msg: "could not find the source hash in the nix build output"}
  }
  $got.0.hash
}

# The pgrx version a source uses, or null if it does not say.
# It comes from Cargo.lock, or from Cargo.toml when the source has no Cargo.lock.
def pgrx-version [expr: string]: nothing -> any {
  # Not piped, so a failed build stops the script.
  let out = (^nix build --impure --no-link --print-out-paths --expr $expr)
  let src = ($out | str trim)

  let lock = ($src | path join "Cargo.lock")
  if ($lock | path exists) {
    let pgrx = (open --raw $lock | from toml | get package | where name == "pgrx")
    return (if ($pgrx | is-empty) { null } else { $pgrx.0.version })
  }

  let manifest = ($src | path join "Cargo.toml")
  if not ($manifest | path exists) {
    return null
  }
  let cargo = (open --raw $manifest | from toml)
  let dependency = ($cargo.dependencies?.pgrx? | default $cargo.workspace?.dependencies?.pgrx?)
  let requirement = if ($dependency | describe | str starts-with "record") {
    $dependency.version?
  } else {
    $dependency
  }
  if $requirement == null {
    return null
  }
  # A requirement like "=0.12.6" or "0.12.6" names the version.
  $requirement | str replace --regex '^[=^~]\s*' ""
}

# The Rust version to build a pgrx extension with, given the pgrx version it uses.
# Each pgrx version only builds with the Rust versions listed for it in nix/cargo-pgrx/versions.json.
# Keep the Rust version of the copied entry if the new pgrx allows it, or else use the newest one it allows.
def rust-for [name: string, release: string, pgrx: string, rust: string]: nothing -> string {
  let pgrx_versions = (open $PGRX_VERSIONS_FILE)
  if $pgrx not-in ($pgrx_versions | columns) {
    error make {msg: $"($name) ($release) uses pgrx ($pgrx), which is not in ($PGRX_VERSIONS_FILE). Add it as described in nix/docs/updating-pgrx-extensions.md."}
  }
  let allowed = ($pgrx_versions | get $pgrx | get rust | columns)
  if $rust in $allowed { $rust } else { $allowed | sort --natural | last }
}

def save-versions [versions: record] {
  $versions | to json --indent 2 | save --force $VERSIONS_FILE
  ^oxfmt $VERSIONS_FILE
}

def main [...files: string] {
  if ($env.BASE_REF? | is-empty) {
    error make {msg: "set BASE_REF to the PR's base branch, like develop"}
  }

  # First add every new entry with the fake hash.
  # An extension only evaluates once versions.json agrees with every upstreamLatestVersion,
  # and evaluating one extension evaluates all of them.
  mut added = []
  for file in $files {
    let name = (ext-name $file)
    let changes = (version-changes $file)
    if ($changes | is-empty) {
      print $"($file): upstreamLatestVersion did not change"
      continue
    }

    for change in $changes {
      let versions = (open $VERSIONS_FILE)
      if $name not-in ($versions | columns) {
        error make {msg: $"($name) is not in ($VERSIONS_FILE)"}
      }
      let result = (add-release $name ($versions | get $name) $change.old $change.new)
      if $result.key != null {
        save-versions ($versions | upsert $name $result.entries)
        $added = ($added | append {name: $name, key: $result.key})
      }
    }
  }

  # Then fill in the source hash and, for pgrx extensions, the pgrx version.
  for new in $added {
    let versions = (open $VERSIONS_FILE)
    let entry = ($versions | get $new.name | get $new.key)
    let expr = (src-expr $new.name ($entry.postgresql | first) $new.key)
    mut entry = ($entry | upsert hash (source-hash $expr))
    print $"($new.name): ($new.key) has hash ($entry.hash)"
    # Save the hash before reading pgrx, which fetches the source with the hash from versions.json.
    save-versions ($versions | upsert $new.name ($versions | get $new.name | upsert $new.key $entry))

    if "pgrx" in ($entry | columns) {
      let pgrx = (pgrx-version $expr)
      if $pgrx != null and $pgrx != $entry.pgrx {
        let rust = (rust-for $new.name $new.key $pgrx $entry.rust)
        print $"($new.name): ($new.key) uses pgrx ($pgrx) with Rust ($rust)"
        $entry = ($entry | upsert pgrx $pgrx | upsert rust $rust)
        let versions = (open $VERSIONS_FILE)
        save-versions ($versions | upsert $new.name ($versions | get $new.name | upsert $new.key $entry))
      }
    }
  }
}

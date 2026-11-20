#!/usr/bin/env nu

# Dependency analysis for PRs: compare closures between ./base and ./head.
#
# usage: nu analyze.nu postgresql <system>
#        nu analyze.nu extensions <system>
#        nu analyze.nu comment
#
# Expects two checkouts in the current directory (head/ and base/) and the
# drvPaths JSON from the eval job at /tmp/{head,base}-drvpaths/<system>.json.
# Writes to /tmp/analysis, or /tmp/comment.md for `comment`.

const OUT = "/tmp/analysis"
const VARIANTS = [
  {attr: "psql_15.bin", pg: "15", name: "PostgreSQL 15", label: "pg15"}
  {attr: "psql_17.bin", pg: "17", name: "PostgreSQL 17", label: "pg17"}
  {attr: "psql_orioledb-17.bin", pg: "orioledb-17", name: "OrioleDB 17", label: "pgorioledb17"}
]

# Run a command and return stdout, failing loudly if it exits non-zero.
# Nushell ignores a failed external command when its output is piped, so check the exit code here.
def cmd [cmd: list<string>]: nothing -> string {
  let result = run-external ...$cmd | complete
  if $result.exit_code != 0 {
    error make {msg: $"($cmd | str join ' ') failed:\n($result.stderr)"}
  }
  $result.stdout
}

# Store path of a package. Fails if it is not already in the binary cache.
def cached-out-path [dir: string, system: string, attr: string]: nothing -> string {
  cmd [nix build $"./($dir)#legacyPackages.($system).($attr)" --no-link --print-out-paths --max-jobs 0] | str trim
}

def same-drv [system: string, attr: string]: nothing -> bool {
  let head = open $"/tmp/head-drvpaths/($system).json" | get -o $attr
  let base = open $"/tmp/base-drvpaths/($system).json" | get -o $attr
  $head != null and $head == $base
}

# Sizes of every path in a closure, plus the closure size of the root.
def closure [path: string]: nothing -> record {
  let data = cmd [nix path-info -r -S --json $path] | from json
  # Nix prints an object keyed by path, Lix and older Nix print a list of objects.
  let items = if ($data | describe | str starts-with "record") {
    $data | transpose path info | each {|r| $r.info | insert path $r.path}
  } else { $data }
  {
    sizes: ($items | select path narSize)
    total: ($items | where path == $path | first | get closureSize)
  }
}

# Table of {name, versions} for a list of store paths.
# The name ends at the first "-" followed by a digit, for example
# /nix/store/<hash>-openssl-3.0.1-lib is "openssl" version "3.0.1-lib".
def name-versions [paths: list<string>]: nothing -> table {
  $paths
  | path basename
  | parse --regex '^[a-z0-9]+-(?<name>.+?)(?:-(?<version>\d.*))?$'
  | default "" version # null when the name has no version
  | group-by name --to-table
  | each {|g| {name: $g.name versions: ($g.items.version | uniq | sort)}}
}

def show-versions [versions: list<string>]: nothing -> string {
  let shown = $versions | where $it != ""
  if ($shown | is-empty) { "-" } else { $shown | str join ", " }
}

# First three numbers of a dotted version, or null if the text has no usable version.
def numbers [text: string]: nothing -> any {
  if ($text =~ '\b[0-9a-f]{7,}\b') { return null } # a git hash has no order
  let found = $text | parse --regex '(\d+(?:\.\d+)+)'
  if ($found | is-empty) { return null }
  $found.0.capture0 | split row "." | into int | append [0 0] | first 3
}

def change-type [old: string, new: string]: nothing -> string {
  let o = numbers $old
  let n = numbers $new
  if $o == null or $n == null or $o == $n { return "CHANGED" }
  if $n.0 != $o.0 {
    if $n.0 > $o.0 { "MAJOR" } else { "DOWNGRADE" }
  } else if $n.1 != $o.1 {
    if $n.1 > $o.1 { "MINOR" } else { "DOWNGRADE" }
  } else if $n.2 > $o.2 { "PATCH" } else { "DOWNGRADE" }
}

# Version changes between two lists of store paths, as a table.
# A package can ship several versions in one closure (multi-version
# extensions), so only the versions that differ are shown.
def dep-changes [old_paths: list<string>, new_paths: list<string>]: nothing -> table {
  let old = name-versions $old_paths | rename name old
  let new = name-versions $new_paths | rename name new
  $old
  | join --outer $new name
  | sort-by name
  | each {|r|
    let o = $r.old?
    let n = $r.new?
    if $o == null {
      {pkg: $r.name old: "-" new: (show-versions $n) kind: "ADDED"}
    } else if $n == null {
      {pkg: $r.name old: (show-versions $o) new: "-" kind: "REMOVED"}
    } else {
      let o_only = $o | where $it != "" and $it not-in $n
      let n_only = $n | where $it != "" and $it not-in $o
      if ($o_only | is-empty) and ($n_only | is-empty) {
        null
      } else if ($o_only | is-empty) {
        {pkg: $r.name old: "-" new: (show-versions $n_only) kind: "ADDED"}
      } else if ($n_only | is-empty) {
        {pkg: $r.name old: (show-versions $o_only) new: "-" kind: "REMOVED"}
      } else {
        {pkg: $r.name old: (show-versions $o_only) new: (show-versions $n_only) kind: (change-type ($o_only | first) ($n_only | first))}
      }
    }
  }
}

# Markdown table of version changes, or "" when nothing changed.
def dep-table [changes: table]: nothing -> string {
  if ($changes | is-empty) { return "" }
  ($changes | rename Dependency "Old Version" "New Version" "Change Type" | to md) + "\n"
}

def mb []: int -> string { $in / 1e6 | into string --decimals 1 }

# The "## Summary" block. Each row in `majors` has one value per column.
def summary [majors: table, what: string, columns: list<string>]: nothing -> string {
  if ($majors | is-empty) {
    return $"## Summary\n\nNo ($what) had MAJOR version updates.\n"
  }
  $"## Summary\n\nThese ($what) had **MAJOR** version updates:\n\n($majors | rename ...$columns | to md)\n"
}

# Write <name>.table.md and <name>.detail.md for every variant.
# `analyze` runs only for variants whose derivation changed.
# It takes a variant and returns {table, detail, majors}, each a list.
def report [system: string, name: string, heading: string, what: string, columns: list<string>, analyze: closure] {
  let results = $VARIANTS | each {|v|
    let title = $"## ($v.name) ($heading)\n"
    if (same-drv $system $v.attr) {
      {table: [$title "No changes, the derivation is identical.\n"] detail: [] majors: []}
    } else {
      do $analyze $v | update table { prepend $title }
    }
  }
  mkdir $OUT
  [(summary ($results.majors | flatten) $what $columns) ...($results.table | flatten)] | str join "\n" | save -f $"($OUT)/($name).table.md"
  $results.detail | flatten | str join "\n" | save -f $"($OUT)/($name).detail.md"
}

def "main postgresql" [system: string] {
  let columns = ["PostgreSQL Version" "Package" "Old Version" "New Version"]
  report $system postgresql "Dependency Changes" packages $columns {|v|
    let old = closure (cached-out-path base $system $v.attr)
    let new = closure (cached-out-path head $system $v.attr)
    let changes = dep-changes $old.sizes.path $new.sizes.path
    let tbl = dep-table $changes

    let delta = $new.total - $old.total
    let sign = if $delta >= 0 { "+" } else { "-" }
    let raw = {|c| $c.sizes | sort-by path | each {|r| $"  ($r.narSize | mb | fill -a right -w 6) MB  ($r.path)"} | str join "\n"}
    {
      table: [(if ($tbl | is-empty) { "No dependency version changes.\n" } else { $tbl })]
      detail: [([
        $"### ($v.name)\n"
        "| | Size |\n|--|------|"
        $"| Old | ($old.total | mb) MB |"
        $"| New | ($new.total | mb) MB |"
        $"| Delta | ($sign)($delta | math abs | mb) MB |\n"
        "<details>\n<summary>Raw Dependency Closure</summary>\n\n```"
        $"Old Dependencies \(closure: ($old.total | mb) MB\):"
        $"(do $raw $old)\n"
        $"New Dependencies \(closure: ($new.total | mb) MB\):"
        $"(do $raw $new)"
        "```\n\n</details>\n"
      ] | str join "\n")]
      majors: ($changes | where kind == "MAJOR" | each {|c| {pg: $v.label pkg: $c.pkg old: $c.old new: $c.new}})
    }
  }
}

# Names of the extensions that support a PostgreSQL major version.
def extension-names [pg: string]: nothing -> list<string> {
  open base/nix/ext/versions.json
  | transpose ext releases
  | where {|r| $r.releases | values | any {|rel| $pg in ($rel.postgresql | into string)}}
  | get ext
  | sort
}

# Real paths of an extension's libraries, one per distinct package.
# A library in lib/ is a symlink to the extension's own package.
# Resolving it makes nix-store list only that package's dependencies.
# Without this, the closure is the whole bundle, which always includes PostgreSQL.
# An extension with several versions can have a different package for each version.
def find-libraries [out: string, ext: string]: nothing -> list<string> {
  [$"($out)/lib/($ext).{so,dylib}" $"($out)/lib/($ext)-[0-9]*.{so,dylib}"]
  | each {|pattern| glob $pattern}
  | flatten
  | path expand
  | uniq
  | sort
}

def "main extensions" [system: string] {
  let columns = ["PostgreSQL Version" "Extension" "Dependency" "Old Version" "New Version"]
  report $system extensions "Extension Dependencies" extensions $columns {|v|
    let old_out = cached-out-path base $system $v.attr
    let new_out = cached-out-path head $system $v.attr
    let found = extension-names $v.pg | each {|ext|
      let old_sos = find-libraries $old_out $ext
      let new_sos = find-libraries $new_out $ext
      if ($old_sos | is-empty) or ($new_sos | is-empty) { return null }
      let old_deps = cmd [nix-store -qR ...$old_sos] | lines | sort
      let new_deps = cmd [nix-store -qR ...$new_sos] | lines | sort
      let changes = dep-changes $old_deps $new_deps
      if ($changes | is-empty) { return null }
      {
        table: $"### Extension: ($ext)\n\n(dep-table $changes)"
        detail: ([
          $"### ($v.name): ($ext)\n"
          "<details>\n<summary>Raw Dependency Tree</summary>\n\n```"
          $"Old \(($old_sos | str join " ")\):\n($old_deps | str join "\n")\n"
          $"New \(($new_sos | str join " ")\):\n($new_deps | str join "\n")"
          "```\n\n</details>\n"
        ] | str join "\n")
        majors: ($changes | where kind == "MAJOR" | each {|c| {pg: $v.pg ext: $ext dep: $c.pkg old: $c.old new: $c.new}})
      }
    }
    {
      table: (if ($found | is-empty) { ["No extension dependency changes.\n"] } else { $found.table })
      detail: $found.detail
      majors: ($found.majors | flatten)
    }
  }
}

def details [system: string, text: string]: nothing -> string {
  if ($text | str trim | is-empty) { return "" }
  $"<details>\n<summary>($system): details</summary>\n\n($text)</details>\n"
}

# One section of the PR comment, built from every analysis-<system> directory.
def section [name: string, title: string]: nothing -> string {
  mut lines = [$"# ($title)\n"]
  mut ok = []
  for dir in (glob analysis/analysis-* | sort) {
    let system = $dir | path basename | str replace "analysis-" ""
    let table = $"($dir)/($name).table.md"
    let detail = $"($dir)/($name).detail.md"
    if ($"($dir)/unavailable.txt" | path exists) {
      $lines ++= [$"**($system):** (open $"($dir)/unavailable.txt" | str trim)\n"]
    } else if not ($table | path exists) {
      $lines ++= [$"**($system):** analysis unavailable \(job failed or was skipped\).\n"]
    } else {
      $ok ++= [{system: $system table: (open --raw $table) detail: (if ($detail | path exists) { open --raw $detail } else { "" })}]
    }
  }
  if not ($ok | is-empty) {
    if ($ok.table | uniq | length) == 1 {
      if ($ok | length) > 1 { $lines ++= [$"Same on: ($ok.system | str join ', ')\n"] }
      $lines ++= [$ok.0.table]
      $lines ++= ($ok | each {|o| details $o.system $o.detail})
    } else {
      $lines ++= ($ok | each {|o| $"<details>\n<summary>($o.system)</summary>\n\n($o.table)\n(details $o.system $o.detail)</details>\n"})
    }
  }
  let text = $lines | str join "\n"
  # GitHub rejects comments over 65536 characters, so each section gets half.
  if ($text | encode utf8 | bytes length) > 30000 {
    $"($text | encode utf8 | bytes at ..<30000 | decode utf8)\n\n... truncated, see the workflow run for the full output ...\n"
  } else { $text }
}

def "main comment" [] {
  [
    "<!-- dependency-analysis -->"
    "Compares the PR against the tip of its base branch.\n"
    (section postgresql "PostgreSQL Package Dependency Analysis")
    (section extensions "Extension Dependency Analysis")
  ] | str join "\n" | save -f /tmp/comment.md
}

def main [] {
  print "usage: analyze.nu postgresql <system> | extensions <system> | comment"
  exit 1
}

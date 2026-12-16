#!/usr/bin/env nu

# Dependency analysis for PRs: compare the packages built from ./base and ./head.
#
# usage: nu analyze.nu analyze <system>
#        nu analyze.nu comment
#
# `analyze` expects two checkouts in the current directory (head/ and base/) and the
# drvPaths JSON from the eval job at /tmp/{head,base}-drvpaths/<system>.json.
# It writes table.md, detail.md and raw.md to /tmp/analysis.
# `comment` reads every analysis/analysis-<system> directory and writes /tmp/comment.md.

const OUT = "/tmp/analysis"

# GitHub rejects comments over 65536 characters.
# Keep the generated part well below that, to leave room for the header and the notes.
const COMMENT_LIMIT = 60000

const NO_CHANGES = "No package changes.\n"

# Run a command and return stdout, failing loudly if it exits non-zero.
# Nushell ignores a failed external command when its output is piped, so check the exit code here.
def cmd [cmd: list<string>]: nothing -> string {
  let result = run-external ...$cmd | complete
  if $result.exit_code != 0 {
    error make {msg: $"($cmd | str join ' ') failed:\n($result.stderr)"}
  }
  $result.stdout
}

# The drvPaths file of one side, as a table of {attr, drv}.
# Attribute names contain dots, so they stay in a column instead of becoming cell paths.
def drv-paths [side: string, system: string]: nothing -> table {
  open $"/tmp/($side)-drvpaths/($system).json" | transpose attr drv
}

# Store paths of the given attributes, as a table of {drv, out}.
# One `nix build` for all of them evaluates the flake only once.
# --max-jobs 0 makes it fail if a package is not already in the binary cache.
def out-paths [side: string, system: string, attrs: list<string>]: nothing -> table {
  let installables = $attrs | each {|a| $"./($side)#legacyPackages.($system).($a)"}
  cmd [nix build ...$installables --json --no-link --max-jobs 0]
  | from json
  | each {|r| {drv: $r.drvPath out: ($r.outputs | values | first)}}
}

# Closure size in bytes of each store path, as a table of {path, size}.
def closure-sizes [paths: list<string>]: nothing -> table {
  let data = cmd [nix path-info -S --json ...$paths] | from json
  # Nix prints an object keyed by path, Lix and older Nix print a list of objects.
  if ($data | describe | str starts-with "record") {
    $data | transpose path info | each {|r| {path: $r.path size: $r.info.closureSize}}
  } else {
    $data | each {|r| {path: $r.path size: $r.closureSize}}
  }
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

# Sort versions by their numbers, so 0.2 comes before 0.10.0.
# Each run of digits is padded to the same width, which makes the text sort in number order.
def sort-versions []: list<string> -> list<string> {
  $in | sort-by {|v|
    let key = $v | parse --regex '(\d+)' | get capture0 | each {|n| $n | fill -a right -c '0' -w 12} | str join "."
    $"($key) ($v)"
  }
}

# Package names in the closure of a store path.
# The name ends at the first "-" that is not followed by a letter, the way Nix splits a name from its version.
def closure-names [path: string]: nothing -> list<string> {
  cmd [nix path-info -r $path]
  | lines
  | path basename
  | parse --regex '^[a-z0-9]{32}-(?<name>.+?)(?:-[^a-zA-Z].*)?$'
  | get name
  | uniq
}

# Version changes from `nix store diff-closures` output, as a table of {pkg, old, new, kind}.
# Each line looks like "openssl: 3.0.15 → 3.0.16, +12.0 KiB".
# Each side lists only the versions that changed, joined with ", ".
# "∅" means no version on that side, and "ε" means a version that is empty.
# The size part only appears for changes of 8 KiB or more.
# Lines with only a size are packages that were rebuilt without a version change, so they are skipped.
#
# A package can ship several versions side by side, like pg_net in the full bundles.
# Then "∅" only means no version was dropped or added, not that the package is new or gone.
# `old_names` and `new_names` are the package names in each closure, to tell those cases apart.
def version-changes [text: string, old_names: list<string>, new_names: list<string>]: nothing -> table {
  $text
  | ansi strip # Nix colours the size even when the output is not a terminal
  | lines
  | parse --regex '^(?<pkg>[^:]+): (?<old>.+?) → (?<new>.+?)(?:, [+-][0-9.]+ KiB)?$'
  | each {|r|
    let old = versions $r.old
    let new = versions $r.new
    let kind = if ($old | is-empty) {
      if $r.pkg in $old_names { "NEW VERSION" } else { "ADDED" }
    } else if ($new | is-empty) {
      if $r.pkg in $new_names { "DROPPED VERSION" } else { "REMOVED" }
    } else {
      change-type ($old | last) ($new | last)
    }
    {pkg: $r.pkg old: (show-versions $old) new: (show-versions $new) kind: $kind}
  }
  | sort-by pkg
}

# One side of a diff-closures line as a sorted list of versions.
# An empty version ("ε") only counts when it is the only one.
def versions [text: string]: nothing -> list<string> {
  if $text == "∅" { return [] }
  let all = $text | split row ", "
  let real = $all | where $it != "ε"
  if ($real | is-empty) { $all } else { $real | sort-versions }
}

# Versions as shown in the tables: "-" for none, and "(none)" for an empty version.
def show-versions [versions: list<string>]: nothing -> string {
  if ($versions | is-empty) { return "-" }
  $versions | each {|v| if $v == "ε" { "(none)" } else { $v }} | str join ", "
}

def mb []: int -> string { $in / 1e6 | into string --decimals 1 }

# Which part of the report an attribute belongs to.
def category [attr: string]: nothing -> record {
  if ($attr | str ends-with ".bin") {
    {order: 0 title: "PostgreSQL bundles"}
  } else if ($attr | str contains ".exts.") {
    {order: 1 title: "Extensions"}
  } else {
    {order: 2 title: "Other packages"}
  }
}

# A line listing attributes, or null when there are none.
# A long list goes in a collapsed block, so the comment stays short but nothing is left out.
def attr-list [what: string, attrs: list<string>]: nothing -> any {
  let count = $attrs | length
  if $count == 0 { return null }
  let names = $attrs | each {|a| $"`($a)`"} | str join ", "
  let noun = if $count == 1 { "package" } else { "packages" }
  if $count <= 6 {
    $"($count) ($noun) ($what): ($names).\n"
  } else {
    $"<details>\n<summary>($count) ($noun) ($what)</summary>\n\n($names)\n</details>\n"
  }
}

# Attribute names as inline code, shortened when there are many.
def show-attrs [attrs: list<string>, max: int = 6]: nothing -> string {
  let shown = $attrs | first $max | each {|a| $"`($a)`"} | str join ", "
  let rest = ($attrs | length) - $max
  if $rest > 0 { $"($shown) and ($rest) more" } else { $shown }
}

def "main analyze" [system: string] {
  let head = drv-paths head $system | rename attr head
  let base = drv-paths base $system | rename attr base
  let both = $head | join --outer $base attr
  let added = $both | where {|r| $r.base? == null} | get attr | sort
  let removed = $both | where {|r| $r.head? == null} | get attr | sort
  let changed = $both | where {|r| $r.head? != null and $r.base? != null and $r.head != $r.base} | sort-by attr

  mkdir $OUT
  if ($changed | is-empty) and ($added | is-empty) and ($removed | is-empty) {
    $NO_CHANGES | save -f $"($OUT)/table.md"
    "" | save -f $"($OUT)/detail.md"
    "" | save -f $"($OUT)/raw.md"
    return
  }

  # Map each changed attribute to its store path on both sides, through its drvPath.
  let attrs = $changed.attr
  let head_outs = if ($attrs | is-empty) { [] } else { out-paths head $system $attrs }
  let base_outs = if ($attrs | is-empty) { [] } else { out-paths base $system $attrs }
  let results = $changed | each {|c|
    let new = $head_outs | where drv == $c.head | get -o 0.out
    let old = $base_outs | where drv == $c.base | get -o 0.out
    if $new == null or $old == null {
      error make {msg: $"No store path for ($c.attr): nix build returned a different drvPath than the eval job."}
    }
    let raw = cmd [nix store diff-closures $old $new] | ansi strip
    # The closure names are only needed when a side has no version, so skip the extra queries otherwise.
    let names = if ($raw =~ '∅') { {old: (closure-names $old) new: (closure-names $new)} } else { {old: [] new: []} }
    {attr: $c.attr old: $old new: $new raw: $raw changes: (version-changes $raw $names.old $names.new)}
  }

  # Attributes with the same version changes share one table, for example postgis built for each PostgreSQL version.
  let groups = $results
  | where {|r| not ($r.changes | is-empty)}
  | insert key {|r| {cat: (category $r.attr) changes: ($r.changes | to nuon)} | to nuon}
  | group-by key --to-table
  | each {|g| {cat: (category $g.items.0.attr) attrs: $g.items.attr changes: $g.items.0.changes}}
  | sort-by {|g| $"($g.cat.order) ($g.attrs.0)"}
  let rebuilt = $results | where {|r| $r.changes | is-empty} | get attr

  let majors = $groups
  | each {|g| $g.changes | where kind == "MAJOR" | insert attrs {$g.attrs}}
  | flatten
  | group-by {|m| [$m.pkg $m.old $m.new] | to nuon} --to-table
  | each {|g| {Dependency: $g.items.0.pkg "Old Version": $g.items.0.old "New Version": $g.items.0.new Packages: (show-attrs ($g.items.attrs | flatten | uniq | sort))}}
  | sort-by Dependency
  let summary = if ($majors | is-empty) {
    "## Summary\n\nNo dependency had a MAJOR version update.\n"
  } else {
    $"## Summary\n\nThese dependencies had a **MAJOR** version update:\n\n($majors | to md)\n"
  }

  let sections = $groups
  | group-by {|g| $g.cat.title} --to-table
  | each {|c|
    let tables = $c.items | each {|g|
      let rows = $g.changes | rename Dependency "Old Version" "New Version" "Change Type"
      $"### (show-attrs $g.attrs 50)\n\n($rows | to md)\n"
    }
    [$"## ($c.items.0.cat.title)\n" ...$tables]
  }
  | flatten
  let others = [
    (attr-list "rebuilt without version changes" $rebuilt)
    (attr-list "added" $added)
    (attr-list "removed" $removed)
  ] | compact
  let others = if ($others | is-empty) { [] } else { ["## Without version changes\n" ...$others] }
  let table = [$summary ...$sections ...$others] | str join "\n"

  # Closure sizes differ between systems, so they go in the per-system details, not in the shared tables.
  let bundles = $results | where {|r| $r.attr | str ends-with ".bin"}
  if ($bundles | is-empty) {
    "" | save -f $"($OUT)/detail.md"
  } else {
    let sizes = closure-sizes ($bundles.old ++ $bundles.new)
    let size_of = {|p| $sizes | where path == $p | get 0.size}
    let rows = $bundles | each {|b|
      let old = do $size_of $b.old
      let new = do $size_of $b.new
      let delta = $new - $old
      {Package: $b.attr Old: $"($old | mb) MB" New: $"($new | mb) MB" Change: $"(if $delta >= 0 { '+' } else { '-' })($delta | math abs | mb) MB"}
    }
    $"Closure sizes:\n\n($rows | to md)\n" | save -f $"($OUT)/detail.md"
  }

  # The full diff-closures output goes only to raw.md in the artifact, never into the PR comment.
  $results
  | each {|r| $"### ($r.attr)\n\n```\n(if ($r.raw | str trim | is-empty) { 'No differences.' } else { $r.raw | str trim })\n```\n"}
  | str join "\n"
  | save -f $"($OUT)/raw.md"
  $table | save -f $"($OUT)/table.md"
}

def details [system: string, text: string]: nothing -> string {
  if ($text | str trim | is-empty) { return "" }
  $"<details>\n<summary>($system): details</summary>\n\n($text)</details>\n"
}

# Split markdown into pieces that each start at a heading, such as one "### " table.
# The tables hold no code blocks or <details> tags, so each piece is safe to drop on its own.
def split-headings []: string -> list<string> {
  $in
  | lines
  | reduce --fold [] {|line, pieces|
    if ($pieces | is-empty) or ($line | str starts-with "#") {
      $pieces | append $line
    } else {
      $pieces | update (($pieces | length) - 1) {|piece| $"($piece)\n($line)"}
    }
  }
  | each {|piece| $"($piece | str trim --right)\n"}
}

# Keep whole blocks, in order, while they fit in the comment limit.
# Cutting inside a block could leave a code block or <details> tag open, which breaks the rest of the comment.
def fit [blocks: list<string>, run: string, limit: int]: nothing -> list<string> {
  mut kept = []
  mut used = 0
  for block in $blocks {
    let size = ($block | encode utf8 | bytes length) + 1
    if $used + $size > $limit { break }
    $kept ++= [$block]
    $used += $size
  }
  let omitted = ($blocks | length) - ($kept | length)
  if $omitted == 0 { return $kept }
  let parts = if $omitted == 1 { "1 more part was" } else { $"($omitted) more parts were" }
  $kept ++ [$"($parts) left out because the comment is too large. The `analysis-<system>` artifacts of the [workflow run]\(($run)\) have the full report.\n"]
}

# The PR comment, built from every analysis-<system> directory.
# The limit is a parameter so tests can force the comment to be cut.
def "main comment" [--limit: int = $COMMENT_LIMIT] {
  mut notes = []
  mut ok = []
  for dir in (glob analysis/analysis-* | sort) {
    let system = $dir | path basename | str replace "analysis-" ""
    let table = $"($dir)/table.md"
    let detail = $"($dir)/detail.md"
    if ($"($dir)/unavailable.txt" | path exists) {
      $notes ++= [$"**($system):** (open $"($dir)/unavailable.txt" | str trim)\n"]
    } else if not ($table | path exists) {
      $notes ++= [$"**($system):** analysis unavailable \(job failed or was skipped\).\n"]
    } else {
      $ok ++= [{system: $system table: (open --raw $table) detail: (if ($detail | path exists) { open --raw $detail } else { "" })}]
    }
  }
  let header = "<!-- dependency-analysis -->"

  # Nothing changed anywhere: one short line instead of a report.
  if ($notes | is-empty) and not ($ok | is-empty) and ($ok | all {|o| $o.table == $NO_CHANGES}) {
    $"($header)\n## Dependency analysis: no package changes \(($ok.system | str join ', ')\)\n" | save -f /tmp/comment.md
    return
  }

  let run = $"($env.GITHUB_SERVER_URL? | default 'https://github.com')/($env.GITHUB_REPOSITORY? | default 'supabase/postgres')/actions/runs/($env.GITHUB_RUN_ID? | default '<run>')"
  # When every system has the same tables, show them once, split at each heading.
  # Otherwise each system gets one collapsed block, which is dropped whole if it does not fit.
  let blocks = if ($ok | is-empty) {
    []
  } else if ($ok.table | uniq | length) == 1 {
    let same = if ($ok | length) > 1 { [$"Same on: ($ok.system | str join ', ')\n"] } else { [] }
    [...$same ...($ok.0.table | split-headings) ...($ok | each {|o| details $o.system $o.detail})]
  } else {
    $ok | each {|o| $"<details>\n<summary>($o.system)</summary>\n\n($o.table)\n(details $o.system $o.detail)</details>\n"}
  }
  let link = if ($ok | is-empty) { [] } else {
    [$"The full `nix store diff-closures` output is in the `analysis-<system>` artifacts of the [workflow run]\(($run)\).\n"]
  }
  # `details` returns "" when a system has no details, so drop those before joining.
  [
    $header
    "# Dependency analysis\n"
    "Compares the packages built by this PR with those of the tip of its base branch.\n"
    ...$notes
    ...(fit ($blocks | where $it != "") $run $limit)
    ...$link
  ] | str join "\n" | save -f /tmp/comment.md
}

def main [] {
  print "usage: analyze.nu analyze <system> | comment"
  exit 1
}

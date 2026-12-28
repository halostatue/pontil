#!/usr/bin/env nu
#MISE description="Report dependencies locked at different versions across packages"
#USAGE flag "--fix" help="Update dependency locks before checking for drift"

# Numeric sort key for a semver string; prerelease and build suffixes ignored.
# Anything unparsable (such as "unlocked") sorts first.
def version-key [version: string] {
  try {
    $version | split row --regex '[-+]' | first | split row '.' | into int
  } catch {
    [-1]
  }
}

# Direct dependencies declared in one package's gleam.toml, each tagged runtime
# or dev, with the version locked in manifest.toml. Transitive dependencies are
# not reported.
def locks [dir: string] {
  let pkg = ($dir | path basename)
  let config = (open ($dir | path join gleam.toml))
  let locked = (open ($dir | path join manifest.toml) | get packages)

  let declared = (
    [
      {scope: "runtime", deps: ($config | get --optional dependencies | default {})}
      {scope: "dev", deps: ($config | get --optional dev-dependencies | default {})}
      {scope: "dev", deps: ($config | get --optional dev_dependencies | default {})}
    ]
    | each {|s| $s.deps | columns | each {|name| {name: $name, scope: $s.scope} } }
    | flatten
  )

  $declared
  | each {|d|
    let lock = ($locked | where name == $d.name | get --optional 0 | default {version: "unlocked", source: ""})
    {
      name: $d.name
      version: $lock.version
      scope: $d.scope
      pkg: (if $lock.source == "local" { $"($pkg) \(local\)" } else { $pkg })
    }
  }
}

def main [--fix] {
  if $fix {
    print "Updating dependency locks..."
    let result = (^mise run --jobs 1 --skip-tools //:deps update | complete)
    if $result.exit_code != 0 {
      error make --unspanned {msg: $"Dependency update failed: ($result.stderr | str trim)"}
    }
    print ($result.stdout | str trim)
  }

  let all = (
    glob packages/*/manifest.toml
    | sort
    | each {|manifest| locks ($manifest | path dirname) }
    | flatten
  )

  let drift = (
    $all
    | group-by name
    | items {|dep, rows| {dep: $dep, rows: $rows} }
    | where ($it.rows | get version | uniq | length) > 1
    | sort-by dep
  )

  if ($drift | is-empty) {
    print "No dependency drift."
    return
  }

  $drift
  | each {|d|
    $d.rows
    | group-by version scope --to-table
    | each {|g| {version: $g.version, scope: $g.scope, packages: ($g.items | get pkg | sort | str join ", ")} }
    | sort-by scope --reverse
    | sort-by --custom {|a, b| (version-key $a.version) < (version-key $b.version) }
    | enumerate
    | each {|it| {dep: (if $it.index == 0 { $d.dep } else { "" }), ...$it.item} }
  }
  | flatten
  | table --index false --theme light
  | print

  print $"($drift | length) dependencies locked at more than one version."
  exit 1
}

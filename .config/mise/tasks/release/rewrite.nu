#!/usr/bin/env nu
#MISE description="Rewrite a package's path dependencies to Hex requirements for publishing"
#USAGE arg "<dir>" help="Package directory, such as packages/pontil_core"
#USAGE flag "--dry-run" help="Print the rewrites without changing gleam.toml"

# Each path dependency becomes ">= X.Y.Z and < (X+1).0.0" from the version
# the sibling package declares. Only [dependencies] is rewritten: Hex does not
# ship dev dependencies. Reads with Nushell; writes with tomato so comments and
# layout in gleam.toml survive.

def main [dir: string, --dry-run] {
  let manifest = ($dir | path join gleam.toml)
  let deps = (open $manifest | get --optional dependencies | default {})

  let rewrites = (
    $deps
    | transpose name spec
    | where {|d| ($d.spec | describe) starts-with "record" and "path" in ($d.spec | columns) }
    | each {|d|
      let sibling = ($dir | path join $d.spec.path gleam.toml | path expand)
      let version = (open $sibling | get version)
      let major = ($version | split row --regex '[.+-]' | first | into int)
      {
        name: $d.name
        path: $d.spec.path
        requirement: $">= ($version) and < ($major + 1).0.0"
      }
    }
  )

  if ($rewrites | is-empty) {
    print $"($manifest): no path dependencies."
    return
  }

  if not $dry_run {
    for r in $rewrites {
      tomato set $"dependencies.($r.name)" $"\"($r.requirement)\"" $manifest | ignore
    }
  }

  print ($rewrites | table --index false --theme light)
}

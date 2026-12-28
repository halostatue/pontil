#!/usr/bin/env nu
#MISE description="Fail if a package refers to a workspace sibling by version instead of path"
#USAGE arg "[files]" var=#true help="gleam.toml files to check (default: every tracked gleam.toml)"

# Workspace siblings must be path dependencies in committed manifests: `release:rewrite`
# turns them into Hex requirements only at publish time, so a version requirement here
# means a rewritten gleam.toml is about to be committed or pushed.

def manifests [] {
  ^git ls-files -- ':(glob)packages/*/gleam.toml' | lines
}

def main [...files: string] {
  let workspace = (manifests | each {|f| open $f | get name })
  let targets = (if ($files | is-empty) { manifests } else { $files })

  let problems = (
    $targets
    | each {|file|
      let config = (open $file)

      ["dependencies", "dev-dependencies", "dev_dependencies"]
      | each {|table|
        $config
        | get --optional $table
        | default {}
        | transpose name spec
        | where {|d| $d.name in $workspace and $d.name != $config.name }
        | where {|d| not (($d.spec | describe) starts-with "record" and "path" in ($d.spec | columns)) }
        | each {|d| {file: $file, table: $table, dependency: $d.name, spec: ($d.spec | to nuon)} }
      }
      | flatten
    }
    | flatten
  )

  if ($problems | is-empty) { return }

  print "Workspace dependencies must use `{ path = \"...\" }`:"
  print ($problems | table --index false --theme light)
  exit 1
}

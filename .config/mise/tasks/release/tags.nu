#!/usr/bin/env nu
#MISE description="Refresh the release workflow's tag triggers from each package's tag_prefix"
#USAGE flag "--check" help="Fail if the workflow is out of date instead of rewriting it"
#USAGE flag "--workflow <file>" help="Workflow to update" default=".github/workflows/release.yml"

# Rewrites the list under `on.push.tags` as one '<tag_prefix>v*.*.*' pattern
# per package. Only those lines change; the rest of the file is untouched.

def patterns [] {
  ^git ls-files -- ':(glob)packages/*/gleam.toml' | lines
  | each {|file|
    let config = (open $file)
    let prefix = ($config | get --optional repository.tag_prefix | default $"($config.name)-")
    $"($prefix)v*.*.*"
  }
  | sort
}

def main [--check, --workflow: string = ".github/workflows/release.yml"] {
  let lines = (open --raw $workflow | lines)

  let start = (
    $lines
    | enumerate
    | where {|l| $l.item =~ '^\s+tags:\s*$' }
    | get --optional 0.index
  )

  if $start == null {
    error make --unspanned {msg: $"($workflow): no `tags:` list found"}
  }

  let indent = ($lines | get $start | parse --regex '^(?<ws>\s+)' | get 0.ws)
  let item_indent = $"($indent)  "

  # The existing list: every following line that is a list item.
  let existing = (
    $lines
    | skip ($start + 1)
    | take while {|l| $l =~ '^\s+- ' }
  )

  let wanted = (patterns | each {|p| $"($item_indent)- '($p)'" })

  if $existing == $wanted {
    print $"($workflow): tag triggers are current."
    return
  }

  if $check {
    print $"($workflow): tag triggers are out of date. Run `mise run release:tags`."
    exit 1
  }

  let updated = (
    ($lines | take ($start + 1))
    | append $wanted
    | append ($lines | skip ($start + 1 + ($existing | length)))
  )

  $updated | str join "\n" | $in + "\n" | save --force $workflow

  print $"($workflow): updated tag triggers."
  $wanted | str trim | print
}

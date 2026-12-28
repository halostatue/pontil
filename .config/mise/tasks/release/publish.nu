#!/usr/bin/env nu
#MISE description="Tag and push the next package release in dependency order"
#USAGE flag "--dry-run" help="Report status and show the next tag message without tagging or pushing"

# Releases go out one tag at a time, dependencies first: a package is tagged only when
# every workspace package it depends on is public on Hex at its current version. Staged
# releases waiting for approval on hex.pm block their dependents until approved; run this
# again after approving.
#
# Must run on an up-to-date, clean `main`. Tags are signed, with the package's
# CHANGELOG.md section as the message.

const hex_api = "https://hex.pm/api"

# --wrapped passes flags such as --show-current through as plain arguments.
def --wrapped run-git [...args: string] {
  let result = (^git ...$args | complete)
  if $result.exit_code != 0 {
    error make --unspanned {msg: $"git ($args | str join ' ') failed: ($result.stderr | str trim)"}
  }
  $result.stdout | str trim
}

# Every workspace package with its tag and its runtime workspace dependencies.
def packages [] {
  let found = (
    ^git ls-files -- ':(glob)packages/*/gleam.toml' | lines
    | each {|file|
      let config = (open $file)
      let prefix = ($config | get --optional repository.tag_prefix | default $"($config.name)-")
      let path_deps = (
        $config
        | get --optional dependencies
        | default {}
        | transpose name spec
        | where {|d| ($d.spec | describe) starts-with "record" and "path" in ($d.spec | columns) }
        | get name
      )
      {
        name: $config.name
        version: $config.version
        tag: $"($prefix)v($config.version)"
        dir: ($file | path dirname)
        deps: $path_deps
      }
    }
  )

  let names = ($found | get name)
  $found | update deps {|p| $p.deps | where {|d| $d in $names } }
}

# Kahn's algorithm: dependencies before dependents, alphabetical among peers.
def topo-sort [pkgs: list] {
  mut remaining = $pkgs
  mut ordered = []

  while not ($remaining | is-empty) {
    let done = ($ordered | get --optional name | default [])
    let ready = (
      $remaining
      | where {|p| $p.deps | all {|d| $d in $done } }
      | sort-by name
    )

    if ($ready | is-empty) {
      let stuck = ($remaining | get name | str join ", ")
      error make --unspanned {msg: $"Dependency cycle among: ($stuck)"}
    }

    $ordered = ($ordered | append $ready)
    let ready_names = ($ready | get name)
    $remaining = ($remaining | where {|p| $p.name not-in $ready_names })
  }

  $ordered
}

def hex-public [name: string, version: string] {
  let response = (http get --full --allow-errors --max-time 15sec $"($hex_api)/packages/($name)/releases/($version)")
  $response.status == 200
}

# A workload identity can only be set up for a package that already exists on Hex, so the
# first release of a package has to be published by hand.
def hex-package-exists [name: string] {
  let response = (http get --full --allow-errors --max-time 15sec $"($hex_api)/packages/($name)")
  $response.status == 200
}

# The changelog section for a version, as a tag message: the heading without `## ` is the
# subject, the section up to the next `## ` heading is the body. `[text][ref]` links
# become `text`; reference definitions are dropped.
def tag-message [dir: string, version: string] {
  let changelog = ($dir | path join CHANGELOG.md)
  let lines = (open --raw $changelog | lines)
  let escaped = ($version | str replace --all '.' '\.')
  # Plain concatenation: `$` and `(` mean interpolation inside $'...'.
  let heading = ('^##\s+' + $escaped + '(\s|$)')

  let start = (
    $lines
    | enumerate
    | where {|l| $l.item =~ $heading }
    | get --optional 0.index
  )

  if $start == null {
    error make --unspanned {msg: $"($changelog): no `## ($version)` section"}
  }

  let subject = ($lines | get $start | str replace --regex '^##\s+' '' | str trim)

  let body = (
    $lines
    | skip ($start + 1)
    | take while {|l| $l !~ '^##\s' }
    | where {|l| $l !~ '^\s*\[[^\]]+\]:\s' }
    | each {|l| $l | str replace --all --regex '\[([^\]]+)\]\[[^\]]*\]' '$1' }
    | str join "\n"
    | str trim
  )

  if ($body | is-empty) { $subject } else { $"($subject)\n\n($body)\n" }
}

# Problems that stop a release: not on main, a dirty tree, or a main that differs from
# origin/main.
def main-problems [] {
  mut problems = []

  let branch = (run-git branch --show-current)
  if $branch != "main" {
    $problems = ($problems | append $"on ($branch), not main")
  }

  if (run-git status --porcelain) != "" {
    $problems = ($problems | append "working tree is not clean")
  }

  run-git fetch --quiet --tags origin main | ignore

  let head = (run-git rev-parse HEAD)
  let upstream = (run-git rev-parse origin/main)
  if $head != $upstream {
    $problems = ($problems | append $"HEAD \(($head | str substring 0..<12)\) does not match origin/main \(($upstream | str substring 0..<12)\)")
  }

  $problems
}

def main [--dry-run] {
  let problems = (main-problems)
  if not ($problems | is-empty) {
    let summary = ($problems | each {|p| $"  - ($p)" } | str join "\n")
    if $dry_run {
      print $"Warning: a real run would refuse:\n($summary)\n"
    } else {
      error make --unspanned {msg: $"Refusing to release:\n($summary)"}
    }
  }

  let remote_tags = (
    run-git ls-remote --tags --refs origin
    | lines
    | each {|l| $l | split row "\t" | last | str replace 'refs/tags/' '' }
  )
  let local_tags = (run-git tag --list | lines)

  # Hex is only asked about packages whose state depends on it. Annotated: an untyped
  # `null` or `{}` fixes the variable's type too narrowly.
  mut public: record = {}
  mut report: list<record> = []
  mut next: any = null

  for pkg in (topo-sort (packages)) {
    let tagged = ($pkg.tag in $remote_tags)

    let state = if $tagged {
      let is_public = (hex-public $pkg.name $pkg.version)
      $public = ($public | upsert $pkg.name $is_public)
      if $is_public { "released" } else { "pending" }
    } else {
      $public = ($public | upsert $pkg.name false)
      let known = $public
      let waiting = ($pkg.deps | where {|d| not ($known | get $d) })
      if not ($waiting | is-empty) {
        $"blocked by ($waiting | str join ', ')"
      } else if $pkg.tag in $local_tags {
        error make --unspanned {msg: $"($pkg.tag) exists locally but not on origin; push or delete it"}
      } else if not (hex-package-exists $pkg.name) {
        "unpublished"
      } else if $next == null {
        $next = $pkg
        "next"
      } else {
        "ready"
      }
    }

    $report = ($report | append {package: $pkg.name, version: $pkg.version, tag: $pkg.tag, state: $state})
  }

  print ($report | table --index false --theme light)

  # Unpublished packages need a first release by hand before the workflow can publish
  # them. Tagging that version afterwards is safe: the workflow skips the upload for
  # a version already on Hex.
  let unpublished = ($report | where state == "unpublished" | get package)
  if not ($unpublished | is-empty) {
    print $"Not on Hex yet: ($unpublished | str join ', '). Publish the first release by hand, add a workload identity for it on hex.pm, then run this again."
  }

  if $next == null {
    let pending = ($report | where state == "pending" | get package)
    if ($pending | is-empty) and ($unpublished | is-empty) {
      print "Every package is released at its current version."
    } else if not ($pending | is-empty) {
      print $"Waiting for Hex approval: ($pending | str join ', ')."
    }
    return
  }

  let message = (tag-message $next.dir $next.version)

  if $dry_run {
    print $"Would tag and push ($next.tag) with this message:\n"
    print $message
    return
  }

  let message_file = (mktemp --tmpdir release-tag.XXXXXX)
  $message | save --force $message_file

  # verbatim-ish: whitespace cleanup keeps `#` lines, which are Markdown here.
  let tagged = (^git tag --sign --cleanup=whitespace --file $message_file $next.tag | complete)
  rm --force $message_file
  if $tagged.exit_code != 0 {
    error make --unspanned {msg: $"git tag failed: ($tagged.stderr | str trim)"}
  }

  run-git push origin $"refs/tags/($next.tag)" | ignore
  print $"Pushed ($next.tag). Run again once the release workflow finishes."
}

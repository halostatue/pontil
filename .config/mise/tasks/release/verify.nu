#!/usr/bin/env nu
#MISE description="Resolve a release tag to its package and check the declared version"
#USAGE arg "<tag>" help="Release tag, such as pontil_core-v2.0.0"
#USAGE flag "--github-output" help="Also append package, version and dir to $GITHUB_OUTPUT"

# Every package in the repository, with the tag prefix it releases under.
# `repository.tag_prefix` defaults to "<name>-" when a package omits it.
def packages [] {
  ^git ls-files -- ':(glob)packages/*/gleam.toml' | lines
  | each {|file|
    let config = (open $file)
    {
      name: $config.name
      version: $config.version
      prefix: ($config | get --optional repository.tag_prefix | default $"($config.name)-")
      dir: ($file | path dirname)
    }
  }
}

def main [tag: string, --github-output] {
  let matches = (packages | where {|p| $tag | str starts-with $"($p.prefix)v" })

  if ($matches | is-empty) {
    error make --unspanned {msg: $"No package releases under tag ($tag)"}
  }

  # The longest prefix wins, in case one package's prefix starts another's.
  let pkg = ($matches | sort-by {|p| $p.prefix | str length } --reverse | first)
  let version = ($tag | str substring ($"($pkg.prefix)v" | str length)..)

  if $version != $pkg.version {
    error make --unspanned {
      msg: $"Tag ($tag) names ($version), but ($pkg.dir)/gleam.toml declares ($pkg.version)"
    }
  }

  if $github_output {
    $"package=($pkg.name)\nversion=($version)\ndir=($pkg.dir)\n"
    | save --append $env.GITHUB_OUTPUT
  }

  print $"($pkg.name) ($version) in ($pkg.dir)"
}

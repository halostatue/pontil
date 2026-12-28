#!/usr/bin/env nu
#MISE description="Sync package test steps in the Gleam workflow"
#USAGE flag "--check" help="Fail if the workflow is out of date"
#USAGE flag "--workflow <file>" help="Workflow to update" default=".github/workflows/gleam.yml"

def packages [] {
  ^git ls-files -- ':(glob)packages/*/gleam.toml'
  | lines
  | sort
  | each {|file|
    let config = (open $file)
    let dir = ($file | path dirname)
    let mise_file = ($dir | path join mise.toml)
    let test_task = if ($mise_file | path exists) {
      open $mise_file | get --optional tasks.test.extends | default ""
    } else {
      ""
    }
    let target = ($config | get --optional target | default "")
    let dual = ($test_task == "gleam:test:dual")

    {
      name: $config.name
      dir: $dir
      test_task: $test_task
      beam: ($dual or $target == "erlang" or $target == "")
      javascript: ($dual or $target == "javascript")
    }
  }
  | where test_task != ""
}

# `delay` adds a pause before `gleam deps download`. Every matrix job downloads each
# package's dependencies at the same time, and Hex rate limits by address.
def step [pkg: record, runtime: string, delay: bool] {
  let pause = if $delay { ["          sleep 15"] } else { [] }
  let test = if $runtime == "erlang" {
    ["          gleam deps download", "          gleam test --target erlang"]
  } else {
    [
      "          gleam deps download"
      $"          gleam test --target javascript --runtime ($runtime)"
    ]
  }

  [
    $"      - name: Test `($pkg.name)`"
    $"        working-directory: ($pkg.dir)"
    "        run: |"
    ...$pause
    ...$test
    ""
  ]
}

def job_test_names [lines: list<string>, job: string] {
  let marker = $"  ($job):"
  let job_start = (
    $lines
    | enumerate
    | where item == $marker
    | get --optional 0.index
  )

  if $job_start == null {
    error make --unspanned {msg: $"Job ($job) not found"}
  }

  let after = ($lines | skip ($job_start + 1))
  let next = (
    $after
    | enumerate
    | where item =~ '^  [A-Za-z0-9_-]+:$'
    | get --optional 0.index
  )
  let job_end = if $next == null {
    $lines | length
  } else {
    $job_start + 1 + $next
  }

  $lines
  | slice $job_start..<$job_end
  | parse --regex '^\s+- name: Test `(?<name>[^`]+)`'
  | get name
}

def order_packages [packages: list<record>, names: list<string>] {
  let existing = (
    $names
    | each {|name|
      $packages | where name == $name | get --optional 0
    }
    | compact
  )
  let added = (
    $packages
    | where {|pkg| $pkg.name not-in $names }
    | sort-by name
  )

  $existing ++ $added
}

def replace_job [job: string, steps: list<string>] {
  let lines = $in
  let marker = $"  ($job):"
  let job_start = (
    $lines
    | enumerate
    | where item == $marker
    | get --optional 0.index
  )

  if $job_start == null {
    error make --unspanned {msg: $"Job ($job) not found"}
  }

  let after = ($lines | skip ($job_start + 1))
  let next = (
    $after
    | enumerate
    | where item =~ '^  [A-Za-z0-9_-]+:$'
    | get --optional 0.index
  )
  let job_end = if $next == null {
    $lines | length
  } else {
    $job_start + 1 + $next
  }

  let job_lines = ($lines | slice $job_start..<$job_end)
  let first_test = (
    $job_lines
    | enumerate
    | where item =~ '^      - name: Test `'
    | get --optional 0.index
  )

  if $first_test == null {
    error make --unspanned {msg: $"No test steps found in ($job)"}
  }

  let prefix = ($lines | slice 0..<($job_start + $first_test))
  let suffix = ($lines | slice $job_end..<($lines | length))
  let separator = if ($suffix | is-empty) { [] } else { [""] }

  $prefix ++ $steps ++ $separator ++ $suffix
}

def main [--check, --workflow: string = ".github/workflows/gleam.yml"] {
  let packages = (packages)
  let lines = (open --raw $workflow | lines)

  let beam = (
    order_packages $packages (job_test_names $lines test-beam)
    | where beam
    | each {|pkg| step $pkg erlang false }
    | flatten
    | drop 1
  )
  let bun = (
    order_packages $packages (job_test_names $lines test-bun)
    | where javascript
    | enumerate
    | each {|it| step $it.item bun ($it.index > 0) }
    | flatten
    | drop 1
  )
  let deno = (
    order_packages $packages (job_test_names $lines test-deno)
    | where javascript
    | enumerate
    | each {|it| step $it.item deno ($it.index > 0) }
    | flatten
    | drop 1
  )
  let node = (
    order_packages $packages (job_test_names $lines test-node)
    | where javascript
    | enumerate
    | each {|it| step $it.item node ($it.index > 0) }
    | flatten
    | drop 1
  )

  let updated_lines = (
    $lines
    | replace_job test-beam $beam
    | replace_job test-bun $bun
    | replace_job test-deno $deno
    | replace_job test-node $node
  )
  let original = ($lines | str join "\n") + "\n"
  let updated = ($updated_lines | str join "\n") + "\n"

  if $original == $updated {
    print $"($workflow): package test steps are current."
    return
  }

  if $check {
    print $"($workflow): package test steps are out of date. Run `mise run gleam:sync`."
    exit 1
  }

  $updated | save --force $workflow
  print $"($workflow): updated package test steps."
  $packages | select name dir test_task beam javascript | table --index false | print
}

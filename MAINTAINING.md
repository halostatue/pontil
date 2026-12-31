# Maintaining

This document builds on [CONTRIBUTING](CONTRIBUTING.md) for maintainers or
anyone who wants to configure their Gleam monorepo similarly to pontil.

## Layout

```text
.config
├── cover
├── mise/tasks
└── styles
    └── config/vocabularies/Project/accept.txt
.github
└── workflows
.rumdl.toml
.typos.toml
.vale.ini
hk.pkl
AI_POLICY.md
CODE_OF_CONDUCT.md
CONTRIBUTING.md
LICENCE.md
licences
MAINTAINING.md
mise.toml
packages
├── pontil
├── pontil_artifact
├── pontil_build
├── pontil_context
├── pontil_core
├── pontil_platform
└── pontil_summary
README.md
SECURITY.md
```

- `packages/*`: each subdirectory is a single Gleam package; each has
  `gleam.toml`, `manifest.toml`, `CHANGELOG.md`, `README.md`, and a
  `mise.toml` that extends the shared task templates
- `.config/mise/tasks/`: tasks for dependency checks, releases, and workflow
  syncing; mostly written in Nu shell
- `.config/cover/`: coverage parsing scripts
- `.config/styles/`: Vale styles and vocabulary;
  `.config/styles/vocabularies/Project/accept.txt` is the project dictionary
- `.github/workflows/`: CI and release automation
- `hk.pkl`: git hook configuration

## Toolchain

Tool versions are set in the root `mise.toml` and locked in `mise.lock`. Tools
may not be added to package `mise.toml`.

## Development Tasks

The root `mise.toml` defines a number of task templates that are extended in
package `mise.toml` definitions. A package should not add new tasks, but any
package specific tasks that are required (e.g.,
`//packages/pontil_platform:platform-info`) should be added as package level
`.config/mise/task` file tasks.

- `extends = "gleam:test"`: Runs `gleam test` for a package with a single
  target (`target = "javascript"` or `target = "erlang"`).

- `extends = "gleam:test:dual"`: Runs `gleam test` for both Erlang and
  JavaScript targets.

- `extends = "gleam:build"`: Runs `gleam build` for a package with a single
  target (`target = "javascript"` or `target = "erlang"`).

- `extends = "gleam:build:dual"`: Runs `gleam build` for both Erlang and
  JavaScript targets.

- `extends = "gleam:build:strict"`: Runs `gleam build --warnings-as-errors`
  for a package with a single target (`target = "javascript"` or
  `target = "erlang"`).

- `extends = "gleam:build:strict:dual"`: Runs
  `gleam build --warnings-as-errors` for both Erlang and JavaScript targets.

- `extends = "gleam:lint"`: Runs `gleam run -m glinter`.

- `extends = "gleam:cover:javascript"`: Builds the package for JavaScript and
  then runs `.config/cover/coverage.mjs` with Node coverage enabled.
  `javascript.source_maps = true` for this to work.

- `extends = "gleam:cover:erlang"`: Builds the package for Erlang and then
  runs `.config/cover/coverage.escript`.

- `extends = "gleam:docs"`: Builds documentation for the package.

- `extends = "gleam:docs:open"`: Builds documentation for the package and then
  opens the documentation in the browser. This assumes macOS `open`.

- `extends = "gleam:clean"`: Removes the `build/` directory for the package.

- `extends = "gleam:format"`: Formats Gleam source and Markdown.

- `extends = "gleam:format:check"`: Checks Gleam source and Markdown for
  formatting mismatches.

- `extends = "gleam:deps"`: Runs `gleam deps` for each package with a provided
  argument. The default command is `download`.

See [Tools and Tasks](CONTRIBUTING.md#tools-and-tasks) for more details.

### Code Coverage

The code coverage tasks exist to _assist_ with a sense of what code branches
are covered, but coverage is not used in CI.

Firstly, the coverage counts vary between JavaScript and Erlang. With the
2026-12-31 release, the coverage for `pontil_core` is 208/229 (90.8%) for
Erlang but 336/363 (92.6%) for JavaScript. Neither of these _quite_ maps back
to the original code, which is 590 lines of Gleam, 40 lines of Erlang FFI, and
47 lines of JavaScript FFI.

Secondly, the reported line numbers are slightly different between JavaScript
and Erlang. This is not a big deal, but added to the coverage count
distinction, this makes trusting the report that much harder.

These reports exist but don't mean anything important.

## Maintenance Tasks

These tasks run in CI (in the `Gleam Quality` job and before each release),
but can be run locally. Most of these also run as git hooks under `hk`.

- `//:deps:drift [--fix]`: Report dependencies locked at different versions
  across packages. Run with `--fix` to run `gleam deps update`.

- `//:deps:paths`: Workspace siblings must be path (`{ path = "..." }`)
  dependencies in committed `gleam.toml` files. This fails if a package refers
  to a workspace sibling by version instead of path.

- `//:gleam:sync [--check]`: Checks (with `--check`) or regenerates the
  per-package test steps in `gleam.yml` test jobs. Which test jobs are updated
  depends on whether the package extends `gleam:test:dual` in `mise.tmol`(all
  jobs are updated), or if the `gleam.toml` sets `target = "erlang"` or
  `target = "javascript"`.

- `//:release:tags [--check]`: Checks (with `--check`) or regenerates the tag
  patterns monitored under `on.push.tags` in `release.yml` from the package's
  `repository.tag_prefix`.

## CI Workflows

- **Gleam Test** (`gleam.yml`): runs on pull requests, pushes to `main`, and
  manual dispatch. The `quality` job runs the consistency checks, a
  warnings-as-errors build, format check, and lint. The `test-*` jobs run each
  package's tests on BEAM, Bun, Deno, and Node across a version matrix.

  JavaScript only packages are tested only on Bun, Deno, and Node; Erlang only
  packages are tested only on the BEAM.

- **Dependency Review** (`dependency-review.yml`): pull request dependency
  review. When a Gleam dependency submission task is written, this should be
  added here.

- **Release** (`release.yml`): publishes to Hex on a package tag. See
  [Releasing](#releasing).

### Harden-Runner

Every job starts with `step-security/harden-runner` using
`egress-policy: block`. Anything not in `allowed-endpoints` is dropped, and
the failure often shows up as a confusing error in a later step, not as an
obvious block. When the pontil project switched from Just to mise,
`jdx/mise-action` failed with "sigstore refused the bundle: error refreshing
TUF metadata" because `tuf-repo-cdn.sigstore.dev:443` was not allowed.

When a step fails for an unknown reason:

1. Open the harden-runner insights link from the run's job summary and look
   for blocked endpoints.

2. Add the host to `allowed-endpoints` in each job that needs it. Jobs have
   separate lists.

3. Do not rerun until the allowlist is fixed.

Pinned action SHAs mean an action upgrade (Dependabot or otherwise) can start
needing a new endpoint. If a Dependabot pull request fails with a network
error, suspect this first.

## Releasing

Releases are per package. A tag named `<tag_prefix>v<version>` (for example
`pontil_core-v2.0.0`) triggers `release.yml`, which publishes that package to
Hex. The release workflow is set up to perform the equivalent of Mix and Rebar
Workload Identity publishing.

### Before Tagging

- Ensure that the version in the package's `gleam.toml` is the version to
  release. Contributors do not change versions; this is done by the
  maintainer.

- The package's `CHANGELOG.md` has a `## <version>` section. The tag message
  is taken from it.

- Workspace dependencies are still `{ path = "..." }` in the committed
  `gleam.toml`.

- You are on a clean `main` that matches `origin/main`.

### Tagging

```fish
mise run release:publish --dry-run
mise run release:publish
```

`//:release:publish` tags and pushes one package per run, dependencies first.
A package is only tagged when every workspace package it depends on is public
on Hex at its current version. It prints a status table for every package:

- `released`: tagged, and public on Hex.

- `pending`: tagged, but not public on Hex (staged; approve it at
  <https://hex.pm/dashboard>).

- `blocked by ...`: a dependency is not public yet.

- `unpublished`: the package is not on Hex at all. See
  [First release](#first-release).

- `next`: the one that this run tags and pushes.

- `ready`: eligible, but another package goes first.

Tags are signed, with the changelog section as the message. After the workflow
finishes (and any staged release is approved), run it again for the next
package.

### What the Workflow Does

1. Checks `//:deps:paths`, `:deps:drift`, `:release:tags --check`, and
   `:gleam:sync --check`.

2. Resolves the tag to a package with `//:release:verify` and fails if the tag
   version does not match `gleam.toml`.

3. Fails if the tagged commit is not an ancestor of `origin/main`.

4. Asks Hex whether the package exists and whether that version is already
   public. A version that is already public is skipped, not re-uploaded.

5. Rewrites the package's path dependencies to Hex requirements with
   `//:release:rewrite` (`>= X.Y.Z and < (X+1).0.0`). This only happens inside
   the job and is never committed.

6. Builds the package and docs tarballs.

7. Exchanges the GitHub OIDC token for a Hex token (workload identity) and
   publishes through the Hex API directly, because Gleam does not support
   workload identities yet.

8. Revokes the Hex token, even if an earlier step failed.

The job runs in the `release` environment with no cache, and with a longer
`minimum_release_age` for mise tools.

### First Release

A workload identity only works for a package that already exists on Hex. The
first release of a new package is published by hand, then a workload identity
is added for it on hex.pm. Tagging that version afterward is safe because the
workflow skips versions that are already public.

### Adding a Package

1. Create `packages/<name>` with `gleam.toml` (including
   `repository.tag_prefix`), `CHANGELOG.md`, and a `mise.toml` extending the
   shared templates.
2. Add an alias in the root `mise.toml` if wanted.
3. Run `mise run release:tags` and `mise run gleam:sync`.
4. Publish the first release by hand and set up the workload identity.

# `pontil_build`

[![Hex.pm][shield-hex]][hexpm] [![Hex Docs][shield-docs]][docs]
[![Apache 2.0][shield-licence]][licence] ![Erlang Compatible][shield-erlang]

An [`esbuild`][esbuild] bundler for GitHub Actions written in Gleam. Bundles
your Gleam action into CommonJS files suitable for use with GitHub Actions:
one for `runs.main`, and optionally one each for `runs.pre` and `runs.post`.

Based on [`esgleam`][esgleam], licensed under Apache-2.0.

> `pontil_build` is a dev dependency. It is invoked as
> `gleam run -m pontil_build` and configured entirely through `gleam.toml`. It
> will warn you if you have installed `pontil_build` as a regular dependency.

## Usage

```sh
gleam add --dev pontil_build@2
```

Add configuration to your `gleam.toml`. All settings are optional at both
project and bundle target level.

```toml
[tools.pontil_build]
outdir = "dist"                 # default: "dist"
esbuild_version = "0.28.2"      # default: 0.28.2
autoinstall = true              # default: true
legal_comments = "external"     # "none" | "inline" | "eof" | "linked" | "external"
minify = true                   # true | false | ["whitespace", "syntax", "identifiers"]
analyze = false                 # false | true | "verbose"

[tools.pontil_build.bundle.main]
entry = "my_action.gleam"       # relative to src/, default: {name}.gleam
outfile = "index.cjs"           # filename in outdir, default: {name}.cjs
minify = true                   # overrides the project setting
analyze = false                 # overrides the project setting
raw = []                        # extra esbuild flags for this bundle target
```

The `main` bundle target (`[tools.pontil_build.bundle.main]`) is always built,
even if the heading is omitted. The `pre` and `post` bundle targets are
optional and will not be built without at least an empty entry present.

```toml
[tools.pontil_build.bundle.pre]
entry = "pre.gleam"             # relative to src/, default: {name}_pre.gleam
outfile = "pre.cjs"             # filename in outdir, default: {name}.pre.cjs
minify = true                   # overrides the project setting
analyze = false                 # overrides the project setting
raw = []                        # extra esbuild flags for this bundle target

[tools.pontil_build.bundle.post]
entry = "post.gleam"            # relative to src/, default: {name}_post.gleam
outfile = "post.cjs"            # filename in outdir, default: {name}.post.cjs
minify = true                   # overrides the project setting
analyze = false                 # overrides the project setting
raw = []                        # extra esbuild flags for this bundle target
```

Bundle target `entry` files _must_ export `pub fn main` and both the `entry`
and `outfile` values must be unique across all bundle targets. Each `entry`
must be a `.gleam` path inside `src/` (no absolute paths or `..` segments),
`outfile` must be a filename, and no two bundle targets may share an `entry`
or an `outfile`.

```toml
# Bad configuration
tools.pontil_build.bundle.main.entry = "../my_action.gleam"
tools.pontil_build.bundle.pre.entry = "my_action.gleam"
tools.pontil_build.bundle.pre.outfile = "index.cjs"
tools.pontil_build.bundle.post.entry = "my_action.gleam"
tools.pontil_build.bundle.post.outfile = "index.cjs"
```

Only `main`, `pre`, and `post` bundle targets are supported; any other table
under `[tools.pontil_build.bundle]` is an error. `esbuild_version`, `outdir`,
`legal_comments`, and `autoinstall` are project settings and are errors in a
bundle target table. `raw` is a bundle target setting only.

Unknown keys are errors with suggestions provided (`rw` is suggested as
`raw`). A suggestion can point to another level: `outfle` in
`[tools.pontil_build]` is reported as "did you mean `outfile`?" with a note
that `outfile` belongs in a target table. Suggestions are never applied
automatically.

Only target tables are allowed directly under `[tools.pontil_build.bundle]`.
Settings directly in the bundle table are the v1 layout, and the build asks
you to run `migrate`. Settings in `tools.pontil_build.bundle` alongside target
tables are an error that `migrate` does not fix.

Then bundle your action:

```sh
gleam run -m pontil_build
```

Targets are built in parallel. Reference the output files from your
`action.yml`. If the output directory contains files that the build did not
write, `pontil_build` prints a warning. The build fails if any target fails.
Each target's `esbuild` command and output are printed in hook order (`pre`,
`main`, `post`) after all targets finish.

## Commands

- `build`: bundle all targets (the default when no arguments are given).
- `install`: download the configured `esbuild` version.
- `migrate`: rewrite `pontil_build` v1 configuration in the v2 layout.
  `migrate --dry-run` prints the result without writing `gleam.toml`.
- `check`: validate the configuration and report every problem, exiting
  non-zero on any error, including a required migration.
- `help` (or `--help`): show usage.

## Migrating from version 1

`pontil_build` v1 kept every setting in `[tools.pontil_build.bundle]`. v2
refuses to build that layout. Run `gleam run -m pontil_build migrate` to move
`entry`, `outfile`, and `raw` to `[tools.pontil_build.bundle.main]` and
everything else to `[tools.pontil_build]`, keeping comments. If an unknown key
looks like a misspelled `entry`, `outfile`, or `raw`, migration stops without
changing `gleam.toml`.

Other keys that `migrate` does not recognize move to `[tools.pontil_build]`,
and the next `build` or `check` reports them. A configuration already in the
v2 layout, or without a `[tools.pontil_build.bundle]` table, is left
unchanged.

Before:

```toml
[tools.pontil_build.bundle]
entry = "my_action.gleam"
outdir = "dist"
outfile = "my_action.cjs"
autoinstall = true
esbuild_version = "0.28.2"
minify = true
analyze = "verbose"
legal_comments = "external"
raw = ["--drop:debugger"]
```

After:

```toml
[tools.pontil_build]
outdir = "dist"
autoinstall = true
esbuild_version = "0.28.2"
minify = true
analyze = "verbose"
legal_comments = "external"

[tools.pontil_build.bundle.main]
entry = "my_action.gleam"
outfile = "my_action.cjs"
raw = ["--drop:debugger"]
```

`gleam run -m pontil_build/install` has been replaced by
`gleam run -m pontil_build install`.

## Fixed defaults

The following `esbuild` options are always set and not configurable:

- `--bundle`
- `--format=cjs`
- `--platform=node`
- `--target=esnext`
- Script mode (calls `main()` in your entry point)

## Semantic versioning

`pontil_build` follows [Semantic Versioning 2.0][semver].

[docs]: https://pontil-build.hexdocs.pm
[esbuild]: https://esbuild.github.io
[enderchief]: https://github.com/Enderchief
[esgleam]: https://esgleam.hexdocs.pm
[hexpm]: https://hex.pm/package/pontil_build
[licence]: https://github.com/halostatue/pontil/blob/main/LICENCE.md
[semver]: https://semver.org/
[shield-docs]: https://img.shields.io/badge/hex-docs-lightgreen.svg?style=for-the-badge "Hex Docs"
[shield-erlang]: https://img.shields.io/badge/target-erlang-f3e155?style=for-the-badge "Erlang Compatible"
[shield-hex]: https://img.shields.io/hexpm/v/pontil_build?style=for-the-badge "Hex Version"
[shield-licence]: https://img.shields.io/hexpm/l/pontil_build?style=for-the-badge&label=licence "Apache 2.0"

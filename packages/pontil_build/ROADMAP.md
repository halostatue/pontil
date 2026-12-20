# `pontil_build` Roadmap

`pontil_build` is currently forked from [`esgleam`][esgleam], but the desire
in the future is to _use_ `esgleam` as a dependency so that there's no
duplication in the ecosystem.

There are also some feature capabilities that could be very interesting to
explore for future versions.

## `action.yml` Sync and Lint

`action.yml` is committed and human-authored — it's the source of truth for
action metadata (name, description, branding, inputs, outputs). `pontil_build`
does not generate or own the full file. Its responsibilities are limited to:

### `runs` Block Patching

The `runs` section is derived from bundle configuration and patched during the
bundle step. Bundle keys map directly to lifecycle hooks:

- `bundle.main` → `runs.main` (path from `outdir`/`outfile`)
- `bundle.pre` → `runs.pre` + optional `runs.pre-if`
- `bundle.post` → `runs.post` + optional `runs.post-if`

```toml
[tools.pontil_build.bundle.main]
entry = "my_action.gleam"
outfile = "main.cjs"

[tools.pontil_build.bundle.post]
entry = "post_my_action.gleam"
outfile = "post.cjs"
if = "always()"
```

Produces/patches in `action.yml`:

```yaml
runs:
  using: "node24"
  main: "dist/main.cjs"
  post: "dist/post.cjs"
  post-if: "always()"
```

Only the `runs` block is touched. Everything else in `action.yml` is left
intact. Requires a comment-preserving YAML rewriter (`yamkit` or similar).

### Build-Time Lint

Linting is a phase of the build, not a separate tool. Warnings are emitted
during every build. To promote warnings to errors (e.g., in CI):

```toml
[tools.pontil_build]
warnings_as_errors = true
```

#### Input/Output Lint

Cross-references input/output calls in Gleam source against the inputs and
outputs declared in the committed `action.yml`. These are matched regardless
of module qualifier — `pontil.get_input(...)`, `core.get_input(...)`, or
unqualified (direct import) are all recognized.

Recognized input functions:

- `get_input`
- `get_input_opts`
- `get_multiline_input`
- `get_multiline_input_opts`
- `get_bool_input`
- `get_bool_input_opts`

Recognized output functions:

- `set_output`

Warnings:

- Input name in source but not declared in `action.yml`
- Declared input never read in source
- Output name in source but not declared in `action.yml`
- Declared output never set in source

Partial extraction is acceptable: conditional or dynamic input names produce
warnings, not errors. Suppression via config or comments is a future
refinement.

Requires a Gleam lexer/parser (glance or similar) for source analysis.

#### `if` Expression Lint

> **TODO**: Investigate what linting is possible/useful for `pre-if` and
> `post-if` values. These are GitHub Actions expressions (e.g., `always()`,
> `success()`, `cancelled()`, context references). Could validate known
> function names, balanced brackets, or flag obviously invalid expressions.

#### Opting Out

For hand-managed `action.yml` files where automatic modification is not
wanted:

```toml
[tools.pontil_build]
action_yml = "manual"       # no patching of runs block (default: "managed")
warnings_as_errors = false  # default
lint = false                # suppress input/output lint entirely
```

Setting `action_yml = "manual"` disables `runs` block patching. Setting
`lint = false` disables input/output warnings. Neither is recommended, but
both are appropriate for projects that maintain `action.yml` entirely by hand.

### What `pontil_build` Does NOT Own

- `name`, `description`, `branding` — authored in `action.yml` directly
- `inputs`, `outputs` — declared in `action.yml` (flat namespace, action-wide)
- No `[tools.pontil_build.action]` section in `gleam.toml` — there's nothing
  to put there that isn't already better expressed in `action.yml` itself

## `sourcemap` Chaining

Gleam 1.16+ emits source maps (`.gleam` → `.mjs`). `esbuild` can consume input
source maps and chain them through bundling. Investigate whether end-to-end
`.gleam` → `.cjs` source maps are achievable for better stack traces in GitHub
Actions logs.

## Upstream Contributions

- `esgleam`: contribute `gleam.toml` configuration support and `esbuild`
  version pinning to reduce API surface. If accepted, `pontil_build` could
  simplify its implementation to delegate to `esgleam`.

[esgleam]: https://esgleam.hexdocs.pm

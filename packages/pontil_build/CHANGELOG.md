# `pontil_build` Changelog

## 2.0.0 / 2026-12-31

`pontil_build` v2 supports `pre` and `post` step building as separate
entry-points. This requires a configuration migration, so a migration tool has
been built using [molt][molt].

- Configuration moves to `[tools.pontil_build]` (project settings) and
  `[tools.pontil_build.bundle.main]`, `.pre`, and `.post` (targets). `minify`
  and `analyze` can be set per target; `raw` is per target only. The v1 layout
  fails with a request to run `gleam run -m pontil_build migrate`.

- Targets are built in parallel. Each target gets its own entry wrapper
  (`gleam.{hook}.mjs`), and output is printed in hook order once all targets
  finish.

- Configuration is validated strictly. Unknown keys, misplaced keys, values of
  the wrong type, `entry` paths outside `src/`, `outfile` values with a
  directory, duplicate `entry` or `outfile` values, and missing entry files
  are errors. Every problem is reported at once, with "did you mean"
  suggestions. Invalid `minify` array values were previously ignored.

- New commands: `build` (default), `install`, `migrate` (`--dry-run`),
  `check`, and `help`. `gleam run -m pontil_build/install` is replaced by
  `gleam run -m pontil_build install`.

- `install` and `build` reinstall `esbuild` when the installed version does
  not match `esbuild_version`; with `autoinstall = false`, a mismatch is an
  error.

- The build fails when `esbuild` does not create a target's `outfile`, and
  warns when the output directory contains files that the build did not write.

- `build`, `dispatch_build`, `install`, and `dispatch_install` with
  `configure`, `project_root`, and `esbuild_directory` run builds and installs
  from Gleam. `BundleConfig` is replaced by `Config` and `Target`, and the
  `esbuild` and `error` module functions and constructors changed to match.

The default [`esbuild`][esbuild] has been bumped to 0.28.2.

## 1.0.0 / 2026-05-03

Initial release of `pontil_build`, an [`esbuild`][esbuild] bundler for GitHub
Actions. Based on [`esgleam`][esgleam].

[esbuild]: https://esbuild.github.io
[esgleam]: https://esgleam.hexdocs.pm
[molt]: https://molt.hexdocs.pm

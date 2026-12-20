# Pontil

A Gleam port of GitHub's [actions/toolkit][toolkit] for writing GitHub
Actions.

This is a monorepo containing the following packages, each published
independently to [Hex][hex]:

<!-- rumdl-disable MD013 -->

| Package                       | Description                              | Targets            |
| ----------------------------- | ---------------------------------------- | ------------------ |
| [`pontil`][pontil]            | High-level API for GitHub Actions        | JavaScript         |
| [`pontil_build`][build]       | `esbuild` bundler for GitHub Actions     | Erlang             |
| [`pontil_context`][context]   | Execution context and webhook event data | Erlang, JavaScript |
| [`pontil_core`][core]         | Core workflow commands and input parsing | Erlang, JavaScript |
| [`pontil_platform`][platform] | Runtime, OS, and architecture detection  | Erlang, JavaScript |
| [`pontil_summary`][summary]   | Job summary builder                      | Erlang, JavaScript |

<!-- rumdl-enable MD013 -->

Most people building GitHub Actions should depend on `pontil` directly. The
sub-packages exist for use cases that don't need the full toolkit or need
Erlang target support.

Functions in pontil packages are marked with `{actions}` or `{portable}` tags.
Functions tagged `{actions}` _only_ work meaningfully in a GitHub Actions
environment (they depend on variables set by GitHub Actions runners and/or
output to files managed by runners). Functions tagged `{portable}` may be used
in any environment, although output configuration may be required (see
`set_output`) and they may perform additional work in a GitHub Actions runner.

## Development

Requires [Gleam][gleam] >= 1.14.0 and [mise][mise]. Sibling packages are path
dependencies; `mise run release:rewrite` turns them into Hex requirements at
publish time.

```sh
mise run test           # Run all tests
mise run lint           # Lint all packages
mise run format:check   # Check formatting
mise run deps:drift     # Report dependencies locked at different versions
mise run release:publish --dry-run   # Show what would be tagged next
```

## Licence

[Apache 2.0](LICENCE.md)

[build]: https://pontil-build.hexdocs.pm
[context]: https://pontil-context.hexdocs.pm
[core]: https://pontil-core.hexdocs.pm
[gleam]: https://gleam.run
[hex]: https://hex.pm
[mise]: https://mise.jdx.dev
[platform]: https://pontil-platform.hexdocs.pm
[pontil]: https://pontil.hexdocs.pm
[summary]: https://pontil-summary.hexdocs.pm
[toolkit]: https://github.com/actions/toolkit

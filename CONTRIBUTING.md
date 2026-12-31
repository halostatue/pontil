# Contributing

Contribution to pontil packages is encouraged: bug reports, discussions,
feature requests, or code contributions. New features should be proposed and
discussed in an [issue][issues].

Before contributing patches, please read the [Licence](LICENCE.md).

Pontil is governed under the [Contributor Covenant Code of Conduct][cccoc].

## Code Guidelines

I have several guidelines to contributing code through pull requests:

- All code changes require tests. In most cases, this will be added or updated
  unit tests. I use [gleeunit][gleeunit].

- I use the Gleam code formatter and [glinter][glinter] for linting to ensure
  consistent styles and formatting. There should be no warnings output from
  compile or test run processes.

- Proposed changes should be on a thoughtfully-named topic branch and
  organized into logical commit chunks as appropriate.

- Use [Conventional Commits][conventional] with my
  [conventions](#commit-conventions).

- Versions must not be updated in pull requests.

- Documentation should be added or updated as appropriate for new or updated
  functionality.

- New dependencies are discouraged and their addition must be discussed,
  regardless whether it is a development dependency, optional dependency, or
  runtime dependency.

- All GitHub Actions checks marked as required must pass before a pull request
  may be accepted and merged.

## AI Contribution Policy

Pontil contributions must be well understood by the submitter and that the
developer can attest to the [Developer Certificate of Origin][dco] for each
pull request (see [LICENCE](LICENCE.md)).

Any contribution (bug, feature request, or pull request) that uses undeclared
AI output will be rejected. For more details, see the
[AI Policy](AI_POLICY.md).

## Commit Conventions

Pontil has adopted a variation of the Conventional Commits format for commit
messages. The following types are permitted:

| Type    | Purpose                                               |
| ------- | ----------------------------------------------------- |
| `feat`  | A new feature                                         |
| `fix`   | A bug fix                                             |
| `chore` | A code change that is neither a bug fix nor a feature |
| `docs`  | Documentation updates                                 |
| `deps`  | Dependency updates, including GitHub Actions.         |

I encourage the use of [Tim Pope's][tpope-qcm] or [Chris Beam's][cbeams]
guidelines on the writing of commit messages

I require the use of [git][trailers1] [trailers][trailers2] for specific
additional metadata and strongly encourage it for others. The conditionally
required metadata trailers are:

- `Breaking-Change`: if the change is a breaking change. **Do not** use the
  shorthand form (`feat!(scope)`) or `BREAKING CHANGE`.

- `Signed-off-by`: this is required for all developers except me, as outlined
  in the [Licence](LICENCE.md#developer-certificate-of-origin).

- `Fixes` or `Resolves`: If a change fixes one or more open [issues][issues],
  that issue must be included in the `Fixes` or `Resolves` trailer. Multiple
  issues should be listed comma separated in the same trailer:
  `Fixes: #1, #5, #7`, but _may_ appear in separate trailers. While both
  `Fixes` and `Resolves` are synonyms, only _one_ should be used in a given
  commit or pull request.

- `Related to`: If a change does not fix an issue, those issue references
  should be included in this trailer.

## Tools and Tasks

The `pontil` project uses `mise` (`mise.toml`) for development dependency
installation and development [tasks][mise-tasks]. See the current tool list
with `mise ls --local`. Use the tools in the project with `mise install`.

There are task templates in `mise.toml` that are used in package-specific
`mise.toml` configurations providing both the project and each package with
the following tasks:

- `:build` (`:build:strict`): build the package (with warnings as errors); if
  a package targets both Erlang and JavaScript, _both_ targets will be built.
  At the root, this is same as `//packages/...:build`
  (`//packages/...:build:strict`).

- `:clean`: clean all build products. At the root, this is the same as
  `//packages/...:clean`.

- `:cover`: report line coverage for packages; JavaScript (Node) coverage
  reporting is preferred over Erlang reporting for dual target packages. At
  the root, this is the same as `//packages/...:cover`. In package
  configurations, this is always defined as depending on the associated
  `:cover:javascript` or `:cover:erlang`.

  - `:cover:javascript` and `:cover:erlang` run the coverage analysis for the
    specific build. At the root, this is the same as
    `//packages/...:cover:javascript` and `//packages/...:cover:erlang`.

- `:deps`: work with dependencies. When working across multiple packages, this
  may trigger Hex.pm rate limiting. At the root, this is the same as
  `//packages/...:deps`.

- `:docs`: build documentation; within packages, `:docs:open` will open the
  built documentation in a browser. At the root, this is the same as
  `//packages/...:docs`.

- `:format`: format the code and markdown. At the root, this is the same as
  `//packages/...:format`.

- `:format:check`: check formatting. At the root, this is the same as
  `//packages/...:format:check`.

- `:lint`: check lint with `glinter`. At the root, this is the same as
  `//packages/...:lint`.

- `:test`: run package tests; if a package targets both Erlang and JavaScript,
  tests against _both_ targets will be run. At the root, this is the same as
  `//packages/...:test`.

When the above tasks are run with `//:{task}`, it will be run for _all_
packages. If run with `//packages/{package}/:{task}`, or `:{task}` is run
inside `packages/{package}`, the local task will be run.

The following task is present _only_ for the project as a whole:

- `//:vale`: lint prose with Vale

The following task is present _only_ for `packages/pontil_platform`:

- `//packages/pontil_platform:platform-info`: show platform info

## Git Hooks

The pontil project uses [`hk`][hk] for Git hooks, defined in `hk.pkl` and
enabled with `hk install --mise`.

## Contributors

Austin Ziegler created pontil.

[cbeams]: https://cbea.ms/git-commit/
[cccoc]: CODE_OF_CONDUCT.md
[conventional]: https://www.conventionalcommits.org/en/v1.0.0/
[credo]: https://github.com/rrrene/credo
[dco]: licences/dco.txt
[gleeunit]: https://gleeunit.hexdocs.pm
[glinter]: https://glinter.hexdocs.pm
[issues]: https://github.com/halostatue/pontil/issues
[mise-tasks]: https://mise.jdx.dev/tasks/
[tpope-qcm]: https://tbaggery.com/2008/04/19/a-note-about-git-commit-messages.html
[trailers1]: https://git-scm.com/docs/git-interpret-trailers
[trailers2]: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt---trailerlttokengtltvaluegt
[hk]: https://hk.jdx.dev

# `pontil/artifact`

[![Hex.pm][shield-hex]][hexpm] [![Hex Docs][shield-docs]][docs]
[![Apache 2.0][shield-licence]][licence] ![JavaScript Compatible][shield-js]

`pontil/artifact` is a Gleam port of the GitHub Actions toolkit
[`@actions/artifact`][toolkit-artifact] package. It builds on top of
[`pontil`][pontil] to provide artifact management for your own GitHub Actions
built in gleam.

## Installation

```bash
gleam add pontil_artifact@1
```

## Usage

The pattern for most operations is the same: build a request, configure
options on the request, and pass it to the operation function. More control
over the network client can be provided: build a client, pass the configured
request to the `dispatch_` operation function; see
[Client Configuration](#client-configuration) for details.

### Upload an artifact

Artifacts are uploaded for a workflow as ZIP archives. The archive is built as
`{artifact-name}.zip` from the list of `files` in `root_directory`. If an
upload contains a single file, the archive can be skipped.

`artifact.upload_request` takes the name of the artifact, the root directory
containing the files to read, and the list of the files to read from the root
directory.

> **NOTE**: Uploads do not perform any path resolution and will reject the
> request if a path is absolute or is not wholly contained in
> `root_directory`. Use [`globlin`][globlin] to discover files by pattern, and
> `artifact.resolve_upload_files` to ensure that the files provided will pass
> validation.

Upload requests are executed with `artifact.upload` and
`artifact.dispatch_upload`.

```gleam
import gleam/int
import gleam/javascript/promise
import pontil
import pontil/artifact

pub fn main() {
  // This reads `dist/index.cjs` and archives it as `index.cjs` in
  // `my-action.zip`.
  let request =
    artifact.upload_request(
      name: "my-action",
      files: ["index.cjs"],
      root_directory: "dist",
    )
    |> artifact.upload_compression_level(9)

  use result <- promise.await(artifact.upload(request))
  case result {
    Ok(uploaded) ->
      pontil.info("Uploaded artifact " <> int.to_string(uploaded.id))
    Error(error) -> pontil.set_failed(artifact.describe_error(error))
  }
  promise.resolve(Nil)
}
```

### Download an artifact

Artifacts can be downloaded by name (`artifact.download_named_request`) or
`id` (`download_request`). If the downloaded artifact is a ZIP archive, it
will be unarchived on download (this can be disabled with
`download_extract_archive(request, False)`).

Download requests are executed with `artifact.download` and
`artifact.dispatch_download`.

```gleam
import gleam/javascript/promise
import pontil
import pontil/artifact

pub fn main() {
  let request =
    artifact.download_named_request("my-action")
    |> artifact.download_path("artifacts")

  use result <- promise.await(artifact.download(request))
  case result {
    Ok(downloaded) ->
      pontil.info("Downloaded to " <> downloaded.download_path)
    Error(error) -> pontil.set_failed(artifact.describe_error(error))
  }
  promise.resolve(Nil)
}
```

### List artifacts

All artifacts can be listed for the current workflow with
`artifact.list_request`. By default, all versions of an artifact will be
listed, but the latest can be shown with `list_latest`.

List requests are executed with `artifact.list` and `artifact.dispatch_list`.

```gleam
import gleam/javascript/promise
import pontil/artifact

pub fn main() {
  let request =
    artifact.list_request()
    |> artifact.list_latest(True)

  use result <- promise.await(artifact.list(request))
  let assert Ok(_response) = result
  promise.resolve(Nil)
}
```

To list artifacts from another workflow run or repository, use `list_find_by`.

```gleam
let request =
  artifact.list_request()
  |> artifact.list_latest(True)
  |> artifact.list_find_by(selection)
```

### Get artifact details

Artifacts can be located for a workflow with `artifact.get_request`, which
will return the newest artifact matching that name.

Get requests are executed with `artifact.get` and `artifact.dispatch_get`.

```gleam
import gleam/javascript/promise
import pontil/artifact

pub fn main() {
  use result <- promise.await(
    artifact.get_request("my-action") |> artifact.get,
  )
  let assert Ok(_artifact) = result
  promise.resolve(Nil)
}
```

To find an artifact in another workflow run or repository, build a request
with `get_find_by` and pass it to `dispatch_get`.

```gleam
import gleam/javascript/promise
import pontil/artifact
import pontil/artifact/client

pub fn main() {
  use result <- promise.await(
    artifact.get_request("my-action")
    |> artifact.get_find_by(selection)
    |> artifact.dispatch_get(client.new()),
  )
  let assert Ok(_artifact) = result
  promise.resolve(Nil)
}
```

### Delete an artifact

The newest artifact with a given name can be deleted from the current workflow
with `artifact.delete_request`.

Delete requests are executed with `artifact.delete` and
`artifact.dispatch_delete`.

```gleam
import gleam/javascript/promise
import pontil/artifact

pub fn main() {
  use result <- promise.await(
    artifact.delete_request("my-action") |> artifact.delete,
  )
  let assert Ok(_deleted) = result
  promise.resolve(Nil)
}
```

To delete an artifact in another workflow run or repository, build a request
with `delete_find_by` and pass it to `dispatch_delete`.

```gleam
import gleam/javascript/promise
import pontil/artifact
import pontil/artifact/client

pub fn main() {
  use result <- promise.await(
    artifact.delete_request("my-action")
    |> artifact.delete_find_by(selection)
    |> artifact.dispatch_delete(client.new()),
  )
  let assert Ok(_deleted) = result
  promise.resolve(Nil)
}
```

### Selecting artifacts from other workflow runs or repositories

Download, list, get, and delete requests can all operate against other
workflows in the current repository or other repositories by creating a
cross-run selection with the `client.FindBy` type and the appropriate request
configuration function. `find_by` lookups return at most 1000 artifacts by
default. Set `ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT` to a positive integer to
change that limit. If the workflow run contains more artifacts, pontil warns
that the results are incomplete.

The same `selection` value can be reused for any number of requests.

```gleam
import gleam/javascript/promise
import pontil/artifact
import pontil/artifact/client

let selection =
  client.FindBy(
    token: "github-token",
    workflow_run_id: 123,
    repository_owner: "owner",
    repository_name: "repo",
  )

let download_response =
  artifact.download_named_request("my-action")
  |> artifact.download_find_by(selection)
  |> artifact.download()

let list_response =
  artifact.list_request()
  |> artifact.list_latest(True)
  |> artifact.list_find_by(selection)
  |> artifact.list()


let get_response =
  artifact.get_request("my-action")
  |> artifact.get_find_by(selection)
  |> artifact.get()


let delete_response =
  artifact.delete_request("my-action")
  |> artifact.delete_find_by(selection)
  |> artifact.delete()
```

## Client configuration

`client.new()` returns a `Client` configured with the default transport and
retry settings. The `client.raw_send`, `client.retry`, and `client.user_agent`
functions modify the client for use with the `artifact.dispatch_*` operations.
Import `pontil/artifact/client` for retry and transport types.

The following optional variables tune behaviour:

- `ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY`
- `ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS`

When `ACTIONS_ORCHESTRATION_ID` is set, it is appended to the default
User-Agent after replacing characters outside `[A-Za-z0-9_.-]` with `_`.

## Runtime support

This package targets JavaScript and only supports GitHub Actions runners.
GHES, Gitea, and Forgejo are not supported and attempts to run requests
targeting these environments will result in errors.

All operations return `Result(_, PontilArtifactError)`. Use `describe_error`
to get a human-readable message.

## Differences from `@actions/artifact`

- The Gleam API uses request builders and `Result` values rather than the
  toolkit class-based API and exceptions.
- Downloads use ranged, resumable HTTP requests with ETag and `Content-Range`
  validation. ZIP extraction validates entry paths, headers, compression
  methods, sizes, and CRCs, so archives accepted by the toolkit may be
  rejected.
- Download retries cover only resumable failures: network errors, stalled
  transfers, and retry-exhausted blob requests. Local file and archive errors
  are not retried.
- Digest checking normalizes hashes and defaults to the resolved artifact's
  listed digest. The toolkit only compares an explicitly supplied
  `expectedHash`.

## Limitations

`pontil/artifact` implements the `@actions/artifact` v2 APIs, which have
limitations.

### Firewall rules required for self-hosted runners

Self-hosted runners behind a firewall must permit calls to
[Actions endpoints][endpoints]. If wildcard rules are not permitted, the
GitHub [meta endpoint][meta] describes the endpoints that must be permitted:

```bash
curl https://api.github.com/meta | jq .domains.actions
```

### Artifacts are immutable

Artifacts are immutable both within and between jobs, so artifacts cannot be
downloaded, modified, and re-uploaded. Workflows that depend on this require
redesign.

### Limit of artifacts for an individual job

Each job in a workflow run has a limit of 10 artifacts.

## Semantic versioning

`pontil/artifact` follows [Semantic Versioning 2.0][semver].

[docs]: https://pontil-artifact.hexdocs.pm
[endpoints]: https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners#communication-between-self-hosted-runners-and-github
[hexpm]: https://hex.pm/package/pontil_artifact
[licence]: https://github.com/halostatue/pontil/blob/main/LICENCE.md
[pontil]: https://pontil.hexdocs.pm
[semver]: https://semver.org/
[shield-docs]: https://img.shields.io/badge/hex-docs-lightgreen.svg?style=for-the-badge "Hex Docs"
[shield-hex]: https://img.shields.io/hexpm/v/pontil_artifact?style=for-the-badge "Hex Version"
[shield-js]: https://img.shields.io/badge/target-javascript-f3e155?style=for-the-badge
[shield-licence]: https://img.shields.io/hexpm/l/pontil_artifact?style=for-the-badge&label=licence "Apache 2.0"
[toolkit-artifact]: https://github.com/actions/toolkit/tree/main/packages/artifact
[meta]: https://api.github.com/meta
[globlin]: https://globlin.hexdocs.pm/

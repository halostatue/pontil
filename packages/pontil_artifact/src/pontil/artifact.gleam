//// Manage GitHub Actions artifacts.
////
//// Build a request with its constructor and optional setters, then pass it to
//// an operation. The default operations use the client from `client.new()`;
//// use the `dispatch_*` operations with a configured client.

import gleam/bool
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import pontil
import pontil/artifact/client.{type Client, type FindBy}
import pontil/artifact/error.{type PontilArtifactError}
import pontil/artifact/internal/download
import pontil/artifact/internal/github
import pontil/artifact/internal/path as path_utils
import pontil/artifact/internal/twirp
import pontil/artifact/internal/upload
import pontil/artifact/internal/util
import pontil/artifact/internal/validation
import pontil/artifact/types
import pontil/context

/// An artifact upload request.
///
/// Construct with `upload_request` and modify with `upload_retention_days`,
/// `upload_compression_level`, and `upload_create_archive`.
pub opaque type UploadRequest {
  UploadRequest(
    name: String,
    files: List(String),
    root_directory: String,
    retention_days: Option(Int),
    compression_level: Option(Int),
    archive: Bool,
  )
}

/// An artifact download request.
///
/// Construct with `download_request` or `download_named_request` and modify
/// with `download_path`, `download_expected_hash`, `download_extract_archive`,
/// and `download_find_by`.
pub opaque type DownloadRequest {
  DownloadRequest(
    selector: types.ArtifactSelector,
    download_path: Option(String),
    expected_hash: Option(String),
    extract: Bool,
    find_by: Option(FindBy),
  )
}

/// An artifact list request.
///
/// Construct with `list_request` and modify with `list_latest` and
/// `list_find_by`.
pub opaque type ListRequest {
  ListRequest(latest: Bool, find_by: Option(FindBy))
}

/// A request to find the newest artifact with a given name.
///
/// Construct with `get_request` and modify with `get_find_by`.
pub opaque type GetRequest {
  GetRequest(name: String, find_by: Option(FindBy))
}

/// A request to delete the newest artifact with a given name.
///
/// Construct with `delete_request` and modify with `delete_find_by`.
pub opaque type DeleteRequest {
  DeleteRequest(name: String, find_by: Option(FindBy))
}

/// Creates an artifact upload request.
///
/// `root_directory` must exist. `files` contains paths relative to it. The
/// upload fails if a path is absolute, escapes `root_directory`, or does not
/// exist.
///
/// By default, files are collected into a ZIP archive (`{name}.zip`). Files are
/// archived with their contents. Directories only store the path relative to
/// `root_directory`, with a trailing slash. The directory's contents are not
/// included.
///
/// Archiving can be skipped with `upload_create_archive(request, False)` for
/// uploads containing only a single file.
pub fn upload_request(
  name name: String,
  files files: List(String),
  root_directory root_directory: String,
) -> UploadRequest {
  UploadRequest(
    name:,
    files:,
    root_directory:,
    retention_days: None,
    compression_level: None,
    archive: True,
  )
}

/// Resolves files against an upload root directory, returning paths
/// relative to that root.
///
/// Input files may be relative to the current working directory or absolute.
/// The returned paths can be passed to `upload_request` with the same
/// `root_directory`.
pub fn resolve_upload_files(
  root_directory root_directory: String,
  files files: List(String),
) -> Result(List(String), PontilArtifactError) {
  path_utils.resolve_upload_files(root_directory:, files:)
}

/// Sets the retention period in days for an upload.
///
/// A retention period of `0` resets the retention period to the repository,
/// organization, or GitHub default (depending on configuration).
///
/// Retention periods cannot exceed the repository, organization, or GitHub
/// maximum retention period (`GITHUB_RETENTION_DAYS`). If a period larger than
/// this value is returned, a warning will be logged and the period will be set
/// to this maximum.
///
/// Negative retention periods are ignored with a warning.
pub fn upload_retention_days(
  request request: UploadRequest,
  days days: Int,
) -> UploadRequest {
  UploadRequest(..request, retention_days: cap_retention_days(days))
}

/// Sets the ZIP compression level for an upload, from 0 (no compression)
/// through 9.
///
/// Values outside of this range are ignored with a warning.
pub fn upload_compression_level(
  request request: UploadRequest,
  level level: Int,
) -> UploadRequest {
  use <- bool.lazy_guard(level < 0 || level > 9, return: fn() {
    pontil.warning(
      "upload_compression_level must be 0 through 9, got "
      <> int.to_string(level),
    )

    request
  })

  UploadRequest(..request, compression_level: Some(level))
}

/// Sets whether an archive is created on upload for a single file upload. The
/// default is `True`. Uploading multiple files always creates an archive on
/// upload.
///
/// If an archive is not created (`upload_create_archive(request, False)`), the
/// artifact name is set to the file's base name.
pub fn upload_create_archive(
  request request: UploadRequest,
  enabled enabled: Bool,
) -> UploadRequest {
  let archive = case request.files, enabled {
    [_], _ -> enabled
    _, False -> {
      pontil.warning(
        "upload_create_archive can only be set to `False` if there is one file provided",
      )
      True
    }
    _, True -> True
  }

  UploadRequest(..request, archive:)
}

/// Creates a download request selecting an artifact by ID.
pub fn download_request(id: Int) -> DownloadRequest {
  new_download_request(types.ById(id))
}

/// Creates a download request selecting the newest artifact by name.
pub fn download_named_request(name: String) -> DownloadRequest {
  new_download_request(types.ByName(name))
}

/// Selects another workflow run or repository for this download.
pub fn download_find_by(
  request request: DownloadRequest,
  selection selection: FindBy,
) -> DownloadRequest {
  DownloadRequest(..request, find_by: Some(selection))
}

/// Sets the artifact download directory, which defaults to `GITHUB_WORKSPACE`.
pub fn download_path(
  request request: DownloadRequest,
  path path: String,
) -> DownloadRequest {
  DownloadRequest(..request, download_path: Some(path))
}

/// Sets the expected SHA256 digest for a download.
///
/// This must be a valid hex string 64 characters long (optionally prefixed with
/// `sha256:`) or an empty string (which clears the expected hash). Any other
/// value will be ignored with a warning. The value will be normalized to
/// `sha256:{lowercase(hash)}` for consistent comparison.
///
/// Without an explicit expected hash, the digest from the resolved artifact is
/// used when available.
///
/// The `digest_mismatch` field from the `dispatch_download` response is `True`
/// if the digest of the downloaded artifact differs from the expected hash, or
/// `False` if they match or no expected hash was set. `expected_digest` is
/// `None` when neither an explicit hash nor an artifact digest was available.
/// `actual_digest` is the digest of the downloaded content.
pub fn download_expected_hash(
  request request: DownloadRequest,
  hash hash: String,
) -> DownloadRequest {
  use <- bool.lazy_guard(!is_valid_hash(hash), return: fn() {
    pontil.warning(
      "download_expected_hash must be a valid SHA256 hash string (64 hex characters)",
    )
    request
  })

  let normalized = string.lowercase(hash)
  let expected_hash = case normalized {
    "" -> None
    "sha256:" <> _ -> Some(normalized)
    _ -> Some("sha256:" <> normalized)
  }

  DownloadRequest(..request, expected_hash:)
}

/// Sets whether a downloaded ZIP archive is extracted after download. The
/// default is `True`.
pub fn download_extract_archive(
  request request: DownloadRequest,
  enabled enabled: Bool,
) -> DownloadRequest {
  DownloadRequest(..request, extract: enabled)
}

/// Creates an artifact list request.
pub fn list_request() -> ListRequest {
  ListRequest(latest: False, find_by: None)
}

/// Sets whether a list should keep only the newest artifact for each name.
pub fn list_latest(
  request request: ListRequest,
  enabled enabled: Bool,
) -> ListRequest {
  ListRequest(..request, latest: enabled)
}

/// Selects another workflow run or repository for this list operation.
pub fn list_find_by(
  request request: ListRequest,
  selection selection: FindBy,
) -> ListRequest {
  ListRequest(..request, find_by: Some(selection))
}

/// Creates an artifact describe request (`get`) to find and describe the newest
/// artifact with `name`.
pub fn get_request(name: String) -> GetRequest {
  GetRequest(name:, find_by: None)
}

/// Selects another workflow run or repository for this get operation.
pub fn get_find_by(
  request request: GetRequest,
  selection selection: FindBy,
) -> GetRequest {
  GetRequest(..request, find_by: Some(selection))
}

/// Creates an artifact delete request for the newest artifact with `name`.
pub fn delete_request(name: String) -> DeleteRequest {
  DeleteRequest(name:, find_by: None)
}

/// Selects another workflow run or repository for this delete operation.
pub fn delete_find_by(
  request request: DeleteRequest,
  selection selection: FindBy,
) -> DeleteRequest {
  DeleteRequest(..request, find_by: Some(selection))
}

/// Returns a description of an artifact error.
pub fn describe_error(error: PontilArtifactError) -> String {
  error.describe_error(error)
}

/// Uploads the artifact described by `request` using the default client.
///
/// Files are ZIP-compressed unless `upload_create_archive(False)` is used with
/// a single file upload. Use `dispatch_upload` with a custom client.
pub fn upload(
  request: UploadRequest,
) -> Promise(Result(types.UploadArtifactResponse, PontilArtifactError)) {
  dispatch_upload(request, client.new())
}

/// Uploads the artifact described by `request` with the given client.
pub fn dispatch_upload(
  request request: UploadRequest,
  client client: Client,
) -> Promise(Result(types.UploadArtifactResponse, PontilArtifactError)) {
  use _ <- pontil.try_sync(supported())

  use uploaded <- promise.try_await(perform_upload(client, request))

  promise.resolve(
    Ok(types.UploadArtifactResponse(
      id: uploaded.id,
      size: uploaded.size,
      digest: uploaded.digest,
    )),
  )
}

/// Downloads the artifact selected by `request` using the default client.
///
/// Build `request` with `download_request` or `download_named_request`. ZIP
/// artifacts are extracted unless `download_extract_archive(False)`
/// is used. Use `dispatch_download` with a custom client.
pub fn download(
  request: DownloadRequest,
) -> Promise(Result(types.DownloadArtifactResponse, PontilArtifactError)) {
  dispatch_download(request, client.new())
}

/// Downloads the artifact selected by `request` with the given client.
pub fn dispatch_download(
  request request: DownloadRequest,
  client client: Client,
) -> Promise(Result(types.DownloadArtifactResponse, PontilArtifactError)) {
  use _ <- pontil.try_sync(validate_selector(request.selector))
  use _ <- pontil.try_sync(supported())
  use downloaded <- promise.try_await(perform_download(client, request))

  let actual_digest = case normalize_digest(downloaded.digest) {
    Some(digest) -> digest
    None -> downloaded.digest
  }
  let expected_digest = case request.expected_hash {
    Some(expected) -> normalize_digest(expected)
    None ->
      case downloaded.artifact_digest {
        Some(digest) -> normalize_digest(digest)
        None -> None
      }
  }
  let digest_mismatch = case expected_digest {
    Some(expected) -> expected != actual_digest
    None -> False
  }

  promise.resolve(
    Ok(types.DownloadArtifactResponse(
      download_path: downloaded.download_path,
      digest_mismatch:,
      expected_digest:,
      actual_digest:,
    )),
  )
}

/// Lists artifacts using the default client.
///
/// Build `request` with `list_request` and modify it with `list_latest` and
/// `list_find_by`. Use `dispatch_list` with a custom client.
pub fn list(
  request: ListRequest,
) -> Promise(Result(types.ListArtifactsResponse, PontilArtifactError)) {
  dispatch_list(request, client.new())
}

/// Lists artifacts with the given client.
pub fn dispatch_list(
  request request: ListRequest,
  client client: Client,
) -> Promise(Result(types.ListArtifactsResponse, PontilArtifactError)) {
  use _ <- pontil.try_sync(supported())

  use artifacts <- promise.try_await(case request.find_by {
    Some(selection) -> github.list_artifacts(client, selection)
    None -> list_twirp_artifacts(client)
  })

  let artifacts = case request.latest {
    True -> filter_latest(artifacts)
    False -> artifacts
  }

  pontil.info(
    "Found " <> int.to_string(list.length(artifacts)) <> " artifact(s)",
  )
  promise.resolve(Ok(types.ListArtifactsResponse(artifacts:)))
}

/// Finds the newest artifact matching `request` using the default client.
///
/// Build a request with `get_request` and modify it with `get_find_by`.
/// Use `dispatch_get` with a custom client.
pub fn get(
  request: GetRequest,
) -> Promise(Result(types.Artifact, PontilArtifactError)) {
  dispatch_get(request, client.new())
}

/// Finds the newest artifact matching a get request with the given client.
pub fn dispatch_get(
  request request: GetRequest,
  client client: Client,
) -> Promise(Result(types.Artifact, PontilArtifactError)) {
  use _ <- pontil.try_sync(validation.artifact_name(request.name))
  use _ <- pontil.try_sync(supported())
  case request.find_by {
    Some(selection) ->
      github.find_artifact(client, selection, request.name, error.GetArtifact)
    None -> {
      use artifact <- promise.try_await(find_artifact(
        client:,
        name: request.name,
        operation: error.GetArtifact,
      ))
      promise.resolve(Ok(from_twirp_artifact(artifact)))
    }
  }
}

/// Deletes the newest artifact matching `request` using the default client.
///
/// Build a request with `delete_request` and modify it with
/// `delete_find_by`. Use `dispatch_delete` with a custom client.
pub fn delete(
  request: DeleteRequest,
) -> Promise(Result(types.DeleteArtifactResponse, PontilArtifactError)) {
  dispatch_delete(request, client.new())
}

/// Deletes the newest artifact matching a delete request with the given
/// client.
pub fn dispatch_delete(
  request request: DeleteRequest,
  client client: Client,
) -> Promise(Result(types.DeleteArtifactResponse, PontilArtifactError)) {
  use _ <- pontil.try_sync(validation.artifact_name(request.name))
  use _ <- pontil.try_sync(supported())

  case request.find_by {
    Some(selection) -> {
      use artifact <- promise.try_await(github.find_artifact(
        client,
        selection,
        request.name,
        error.DeleteArtifact,
      ))
      use id <- promise.try_await(github.delete_artifact(
        client,
        selection,
        artifact.id,
      ))
      pontil.info(
        "Artifact '"
        <> request.name
        <> "' (ID: "
        <> int.to_string(id)
        <> ") deleted",
      )
      promise.resolve(Ok(types.DeleteArtifactResponse(id:)))
    }
    None -> delete_twirp_artifact(client, request.name)
  }
}

fn perform_download(
  client: Client,
  request: DownloadRequest,
) -> Promise(Result(download.Downloaded, PontilArtifactError)) {
  case request.find_by {
    None ->
      download.artifact(
        client,
        request.selector,
        request.download_path,
        !request.extract,
      )
    Some(selection) -> perform_find_by_download(client:, selection:, request:)
  }
}

fn perform_find_by_download(
  client client: Client,
  selection selection: client.FindBy,
  request request: DownloadRequest,
) -> Promise(Result(download.Downloaded, PontilArtifactError)) {
  use #(id, artifact_digest) <- promise.try_await(resolve_find_by_artifact(
    client:,
    selection:,
    selector: request.selector,
  ))
  use url <- promise.try_await(github.download_url(client, selection, id))
  use downloaded <- promise.try_await(download.from_url_for(
    client,
    url,
    request.download_path,
    !request.extract,
    "github:" <> int.to_string(id),
  ))
  promise.resolve(Ok(download.Downloaded(..downloaded, artifact_digest:)))
}

fn resolve_find_by_artifact(
  client client: Client,
  selection selection: client.FindBy,
  selector selector: types.ArtifactSelector,
) -> Promise(Result(#(Int, Option(String)), PontilArtifactError)) {
  case selector {
    types.ById(id) ->
      github.find_artifact_by_id(client, selection, id)
      |> promise.map(
        result.map(_, fn(artifact) { #(id, listed_digest(artifact)) }),
      )
    types.ByName(name) ->
      github.find_artifact(client, selection, name, error.DownloadArtifact)
      |> promise.map(
        result.map(_, fn(artifact) { #(artifact.id, artifact.digest) }),
      )
  }
}

fn listed_digest(artifact: Option(types.Artifact)) -> Option(String) {
  case artifact {
    Some(artifact) -> artifact.digest
    None -> None
  }
}

fn list_twirp_artifacts(
  client: Client,
) -> Promise(Result(List(types.Artifact), PontilArtifactError)) {
  use ids <- pontil.try_sync(util.backend_ids())
  use response <- promise.try_await(twirp.list_artifacts(
    client,
    twirp.ListArtifactsRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name_filter: None,
      id_filter: None,
    ),
  ))
  promise.resolve(Ok(list.map(response.artifacts, from_twirp_artifact)))
}

fn delete_twirp_artifact(
  client: Client,
  name: String,
) -> Promise(Result(types.DeleteArtifactResponse, PontilArtifactError)) {
  use artifact <- promise.try_await(find_artifact(
    client:,
    name:,
    operation: error.DeleteArtifact,
  ))
  use response <- promise.try_await(twirp.delete_artifact(
    client,
    twirp.DeleteArtifactRequest(
      workflow_run_backend_id: artifact.workflow_run_backend_id,
      workflow_job_run_backend_id: artifact.workflow_job_run_backend_id,
      name: artifact.name,
    ),
  ))
  pontil.info(
    "Artifact '"
    <> name
    <> "' (ID: "
    <> int.to_string(response.artifact_id)
    <> ") deleted",
  )
  promise.resolve(Ok(types.DeleteArtifactResponse(id: response.artifact_id)))
}

fn validate_selector(
  selector: types.ArtifactSelector,
) -> Result(Nil, PontilArtifactError) {
  case selector {
    types.ByName(name) -> validation.artifact_name(name)
    types.ById(_) -> Ok(Nil)
  }
}

fn new_download_request(selector: types.ArtifactSelector) -> DownloadRequest {
  DownloadRequest(
    selector:,
    download_path: None,
    expected_hash: None,
    extract: True,
    find_by: None,
  )
}

fn find_artifact(
  client client: Client,
  name name: String,
  operation operation: error.ArtifactOperation,
) -> Promise(Result(twirp.Artifact, PontilArtifactError)) {
  use ids <- pontil.try_sync(util.backend_ids())
  use response <- promise.try_await(twirp.list_artifacts(
    client,
    twirp.ListArtifactsRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name_filter: Some(name),
      id_filter: None,
    ),
  ))

  case newest(response.artifacts) {
    Error(Nil) ->
      promise.resolve(
        Error(error.ArtifactNotFound(error.ByName(name), operation)),
      )
    Ok(artifact) -> {
      case list.length(response.artifacts) > 1 {
        True ->
          pontil.debug(
            "More than one artifact found for a single name, returning newest (id: "
            <> int.to_string(artifact.database_id)
            <> ")",
          )
        False -> Nil
      }
      promise.resolve(Ok(artifact))
    }
  }
}

fn newest(artifacts: List(twirp.Artifact)) -> Result(twirp.Artifact, Nil) {
  list.max(artifacts, with: fn(left, right) {
    int.compare(left.database_id, right.database_id)
  })
}

fn filter_latest(artifacts: List(types.Artifact)) -> List(types.Artifact) {
  let sorted =
    list.sort(artifacts, fn(left, right) { int.compare(right.id, left.id) })
  let #(_, latest) =
    list.fold(sorted, #(set.new(), []), fn(acc, artifact) {
      let #(seen, latest) = acc
      case set.contains(seen, artifact.name) {
        True -> acc
        False -> #(set.insert(seen, artifact.name), [artifact, ..latest])
      }
    })
  list.reverse(latest)
}

fn from_twirp_artifact(artifact: twirp.Artifact) -> types.Artifact {
  types.Artifact(
    created_at: artifact.created_at,
    digest: artifact.digest,
    id: artifact.database_id,
    name: artifact.name,
    size: artifact.size,
  )
}

fn supported() -> Result(Nil, PontilArtifactError) {
  use <- bool.guard(
    context.is_gitea(),
    return: Error(error.UnsupportedServer(context.Gitea)),
  )
  use <- bool.guard(
    context.is_ghes(),
    return: Error(error.UnsupportedServer(context.GHES)),
  )
  Ok(Nil)
}

fn cap_retention_days(requested: Int) -> Option(Int) {
  use <- bool.lazy_guard(requested < 0, return: fn() {
    pontil.warning(
      "upload_retention_requested cannot be negative, got "
      <> int.to_string(requested),
    )
    None
  })

  use <- bool.guard(requested == 0, return: None)

  case maximum_retention_days() {
    Some(maximum) if maximum < requested -> {
      pontil.warning(
        "upload_retention_days "
        <> int.to_string(requested)
        <> " is greater than the repository maximum retention "
        <> int.to_string(maximum),
      )
      Some(maximum)
    }
    _ -> Some(requested)
  }
}

fn maximum_retention_days() -> Option(Int) {
  case pontil.env_get_nonempty("GITHUB_RETENTION_DAYS") {
    None -> None
    Some(value) ->
      case int.parse(value) {
        Ok(value) -> Some(value)
        Error(Nil) -> None
      }
  }
}

fn normalize_digest(digest: String) -> Option(String) {
  let digest = string.lowercase(digest)
  let hex = case digest {
    "sha256:" <> rest -> rest
    _ -> digest
  }
  case is_hex_hash(hex, 0) {
    True -> Some("sha256:" <> hex)
    False -> None
  }
}

fn is_valid_hash(hash: String) -> Bool {
  case hash {
    "" -> True
    "sha256:" <> rest -> is_hex_hash(rest, 0)
    _ -> is_hex_hash(hash, 0)
  }
}

fn is_hex_hash(hash: String, length: Int) -> Bool {
  case hash {
    "" -> length == 64
    "a" <> rest
    | "b" <> rest
    | "c" <> rest
    | "d" <> rest
    | "e" <> rest
    | "f" <> rest
    | "A" <> rest
    | "B" <> rest
    | "C" <> rest
    | "D" <> rest
    | "E" <> rest
    | "F" <> rest
    | "0" <> rest
    | "1" <> rest
    | "2" <> rest
    | "3" <> rest
    | "4" <> rest
    | "5" <> rest
    | "6" <> rest
    | "7" <> rest
    | "8" <> rest
    | "9" <> rest -> is_hex_hash(rest, length + 1)
    _ -> False
  }
}

fn perform_upload(
  client: Client,
  request: UploadRequest,
) -> Promise(Result(upload.Uploaded, PontilArtifactError)) {
  use <- bool.lazy_guard(!request.archive, fn() {
    upload.raw(
      client,
      request.files,
      request.root_directory,
      request.retention_days,
    )
  })

  upload.archived(
    client,
    request.name,
    request.files,
    request.root_directory,
    request.retention_days,
    request.compression_level,
  )
}

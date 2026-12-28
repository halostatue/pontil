//// Errors returned by artifact operations.

import gleam/fetch
import gleam/http.{type Method}
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import io_stream/error as stream_error
import pontil/artifact/types
import pontil/context
import simplifile

/// A configuration failure and the environment variable involved.
pub type ConfigurationError {
  MissingEnvironmentVariable(variable: String)
  InvalidEnvironmentVariable(variable: String)
}

/// An invalid artifact name or file path.
pub type ValidationError {
  InvalidArtifactName(name: String)
  InvalidFilePath(path: String)
}

/// Why a runtime token cannot provide Results backend IDs.
pub type RuntimeTokenError {
  MalformedRuntimeToken
  InvalidRuntimeTokenClaims
}

/// A failure from an artifact, blob, or GitHub HTTP request.
pub type RequestError {
  ArtifactServiceRejected(method: types.ArtifactServiceMethod)
  ArtifactStorageQuotaExceeded
  FetchError(
    target: types.RequestTarget,
    method: Method,
    error: fetch.FetchError,
  )
  InvalidArtifactServiceUrl(method: types.ArtifactServiceMethod)
  InvalidBlobQuery(method: types.BlobServiceMethod)
  InvalidBlobUrl(method: types.BlobServiceMethod)
  InvalidGitHubUrl(method: types.GitHubServiceMethod)
  JsonError(
    target: types.RequestTarget,
    method: Method,
    error: json.DecodeError,
  )
  MissingRedirectLocation
  ResponseDecodeError(
    method: types.ArtifactServiceMethod,
    error: json.DecodeError,
  )
  RetryExhausted(
    target: types.RequestTarget,
    attempts: Int,
    error: RequestError,
  )
  RetryWaitExceeded(
    target: types.RequestTarget,
    wait_ms: Int,
    maximum_ms: Int,
    error: RequestError,
  )
  UnexpectedStatus(
    target: types.RequestTarget,
    method: Method,
    status: Int,
    message: Option(String),
  )
}

/// A failure while moving artifact content to or from storage.
pub type TransferError {
  DownloadStalled
  FileError(path: String, error: simplifile.FileError)
  FilesNotFoundError(files: List(String))
  InvalidContentRange(reason: ContentRangeError)
  MissingBlobEtag
  SkipArchiveRequiresSingleFile(count: Int)
  StreamError(path: String, error: stream_error.StreamError)
  StreamOpenError(path: String, error: stream_error.SystemError)
  UploadStalled
  UploadTaskRejected(message: String)
}

/// A structural problem with a blob Content-Range response.
pub type ContentRangeError {
  ContentRangeHeaderMissing
  ContentRangeHeaderMalformed(value: String)
  ContentRangeValueMalformed(value: String)
  ContentRangeValuesInconsistent
  UnexpectedContentRangeStatus(status: Int)
  UnexpectedContentRangeStart(expected: Int, actual: Int)
  ContentRangeLengthMismatch(expected: Int, actual: Int)
  UnexpectedPartialResponse
  InvalidRequestRange(value: String)
}

/// A failure while creating or extracting an artifact archive.
pub type ArchiveError {
  InvalidZipArchive(error: ZipError)
  UnsafeArchivePath(path: String)
  UnsupportedZipCompression(method: Int)
}

/// A structural ZIP failure.
pub type ZipError {
  ArchiveEndedEarly
  DeflateFailed
  EntryNameNotUtf8
  EntryRangesInvalid
  EntryIntegrityMismatch
  InvalidCompressionLevel(level: Int)
  InvalidDeflateOutput
  InvalidStreamOffset
  InvalidStreamRemainder
  MissingZipStructure(structure: ZipStructure)
  TruncatedZipStructure(structure: ZipStructure)
  InconsistentZipStructure(structure: ZipStructure)
  UnsupportedEncryption
}

/// A section of a ZIP archive.
pub type ZipStructure {
  CentralDirectory
  EndRecord
  EntryName
  ExtraField
  LocalHeader
  Zip64EndRecord
  Zip64ExtraField
  Zip64Locator
}

/// The artifact identity used in a not-found error.
pub type ArtifactLookup {
  ById(Int)
  ByName(String)
}

/// The operation that looked up an artifact.
pub type ArtifactOperation {
  DownloadArtifact
  GetArtifact
  DeleteArtifact
}

/// Errors returned by artifact operations.
pub type PontilArtifactError {
  Archive(ArchiveError)
  ArtifactNotFound(selector: ArtifactLookup, operation: ArtifactOperation)
  Configuration(ConfigurationError)
  DownloadFailed(attempts: Int, error: PontilArtifactError)
  Request(RequestError)
  RuntimeToken(RuntimeTokenError)
  Transfer(TransferError)
  UnsupportedServer(server: context.ServerType)
  Validation(ValidationError)
}

/// Wraps a configuration error in the public artifact error.
pub fn configuration(error: ConfigurationError) -> PontilArtifactError {
  Configuration(error)
}

/// Wraps a runtime token error in the public artifact error.
pub fn runtime_token(error: RuntimeTokenError) -> PontilArtifactError {
  RuntimeToken(error)
}

/// Wraps a request error in the public artifact error.
pub fn request(error: RequestError) -> PontilArtifactError {
  Request(error)
}

/// Wraps a transfer error in the public artifact error.
pub fn transfer(error: TransferError) -> PontilArtifactError {
  Transfer(error)
}

/// Wraps an archive error in the public artifact error.
pub fn archive(error: ArchiveError) -> PontilArtifactError {
  Archive(error)
}

/// Wraps a validation error in the public artifact error.
pub fn validation(error: ValidationError) -> PontilArtifactError {
  Validation(error)
}

/// Returns a human-readable artifact error.
pub fn describe_error(error: PontilArtifactError) -> String {
  case error {
    Archive(archive_error) -> describe_archive_error(archive_error)
    ArtifactNotFound(selector, operation) ->
      describe_artifact_not_found(selector, operation)
    Configuration(configuration_error) ->
      describe_configuration_error(configuration_error)
    DownloadFailed(attempts, download_error) ->
      "Artifact download failed after "
      <> int.to_string(attempts)
      <> " attempts: "
      <> describe_cause(download_error)
    Request(request_error) -> describe_request_error(request_error)
    RuntimeToken(runtime_token_error) ->
      describe_runtime_token_error(runtime_token_error)
    Transfer(transfer_error) -> describe_transfer_error(transfer_error)
    UnsupportedServer(server) -> describe_unsupported_server(server)
    Validation(validation_error) -> describe_validation_error(validation_error)
  }
}

/// Returns a human-readable immediate cause without recursive context.
pub fn describe_cause(error: PontilArtifactError) -> String {
  case error {
    Request(request_error) -> describe_request_cause(request_error)
    DownloadFailed(_, cause) ->
      case cause {
        Request(request_error) -> describe_request_cause(request_error)
        _ -> describe_error(cause)
      }
    _ -> describe_error(error)
  }
}

fn describe_configuration_error(error: ConfigurationError) -> String {
  case error {
    MissingEnvironmentVariable(variable:) ->
      "Unable to get the " <> variable <> " env variable"
    InvalidEnvironmentVariable(variable:) ->
      "Invalid value set for " <> variable <> " env variable"
  }
}

fn describe_validation_error(error: ValidationError) -> String {
  case error {
    InvalidArtifactName("") ->
      "Provided artifact name input during validation is empty"
    InvalidArtifactName(name) ->
      "The artifact name is not valid: " <> name <> invalid_characters(True)
    InvalidFilePath("") -> "Provided file path input during validation is empty"
    InvalidFilePath(path) ->
      "The path for one of the files in artifact is not valid: "
      <> path
      <> invalid_characters(False)
  }
}

fn describe_runtime_token_error(error: RuntimeTokenError) -> String {
  case error {
    MalformedRuntimeToken -> "Invalid token specified"
    InvalidRuntimeTokenClaims ->
      "Failed to get backend IDs: The provided JWT token is invalid and/or missing claims"
  }
}

fn describe_request_error(error: RequestError) -> String {
  case error {
    ArtifactServiceRejected(method) ->
      types.artifact_service_method_name(method)
      <> ": response from backend was not ok"
    ArtifactStorageQuotaExceeded ->
      "Artifact storage quota has been hit. Unable to upload any new artifacts.\nMore info on storage limits: https://docs.github.com/en/billing/managing-billing-for-github-actions/about-billing-for-github-actions#calculating-minute-and-storage-spending"
    FetchError(target, method, fetch_error) ->
      with_target(target, describe_fetch_error(method, fetch_error))
    InvalidArtifactServiceUrl(method) ->
      with_target(types.ArtifactService(method), "Invalid artifact service URL")
    InvalidBlobQuery(method) ->
      with_target(types.BlobService(method), "Invalid blob URL query")
    InvalidBlobUrl(method) ->
      with_target(types.BlobService(method), "Invalid blob URL")
    InvalidGitHubUrl(method) ->
      with_target(types.GitHubService(method), "Invalid GitHub API URL")
    JsonError(target, _, json_error) ->
      with_target(target, describe_json_error(json_error))
    MissingRedirectLocation ->
      "Artifact download response did not include a Location header"
    ResponseDecodeError(method, _) ->
      with_target(types.ArtifactService(method), "Invalid response body")
    RetryExhausted(target, attempts, request_error) ->
      with_target(
        target,
        "Failed to make request after "
          <> int.to_string(attempts)
          <> " attempts: "
          <> describe_request_cause(request_error),
      )
    RetryWaitExceeded(target, wait_ms, maximum_ms, request_error) ->
      with_target(
        target,
        "Retry wait of "
          <> int.to_string(wait_ms)
          <> " ms would exceed the maximum total retry wait of "
          <> int.to_string(maximum_ms)
          <> " ms: "
          <> describe_request_cause(request_error),
      )
    UnexpectedStatus(target, _, status, message) ->
      with_target(target, describe_status(target:, status:, message:))
  }
}

fn describe_request_cause(error: RequestError) -> String {
  case error {
    RetryExhausted(_, attempts, _) ->
      "retry attempts exhausted after "
      <> int.to_string(attempts)
      <> " attempts"
    RetryWaitExceeded(_, wait_ms, maximum_ms, _) ->
      "retry wait of "
      <> int.to_string(wait_ms)
      <> " ms exceeds "
      <> int.to_string(maximum_ms)
      <> " ms"
    _ -> without_target(error)
  }
}

fn without_target(error: RequestError) -> String {
  case error {
    FetchError(_, method, fetch_error) ->
      describe_fetch_error(method, fetch_error)
    JsonError(_, _, json_error) -> describe_json_error(json_error)
    UnexpectedStatus(target, _, status, message) ->
      describe_status(target:, status:, message:)
    _ -> describe_request_error(error)
  }
}

fn describe_transfer_error(error: TransferError) -> String {
  case error {
    DownloadStalled -> "Blob storage did not provide data within 30000 ms"
    FileError(path, file_error) ->
      path <> ": " <> simplifile.describe_error(file_error)
    FilesNotFoundError([]) -> "No files were found to upload"
    FilesNotFoundError(files) ->
      "No files were found to upload: " <> string.join(files, with: ", ")
    InvalidContentRange(reason) ->
      "Invalid blob Content-Range: " <> describe_content_range_error(reason)
    MissingBlobEtag -> "Blob response did not include an ETag"
    SkipArchiveRequiresSingleFile(_) ->
      "upload_create_archive(False) is only supported when uploading a single file"
    StreamError(path, stream_error) ->
      path <> ": " <> describe_stream_error(stream_error)
    StreamOpenError(path, stream_error) ->
      path <> ": " <> describe_system_error(stream_error)
    UploadStalled -> "Upload progress stalled."
    UploadTaskRejected(message) -> "Upload task rejected: " <> message
  }
}

fn describe_content_range_error(error: ContentRangeError) -> String {
  case error {
    ContentRangeHeaderMissing -> "header is missing"
    ContentRangeHeaderMalformed(value) -> "header is malformed: " <> value
    ContentRangeValueMalformed(value) -> "value is not an integer: " <> value
    ContentRangeValuesInconsistent -> "values are inconsistent"
    UnexpectedContentRangeStatus(status) ->
      "expected status 206, got " <> int.to_string(status)
    UnexpectedContentRangeStart(expected, actual) ->
      "expected start offset "
      <> int.to_string(expected)
      <> ", got "
      <> int.to_string(actual)
    ContentRangeLengthMismatch(expected, actual) ->
      "body length does not match: expected "
      <> int.to_string(expected)
      <> " bytes, got "
      <> int.to_string(actual)
    UnexpectedPartialResponse -> "unexpected partial response"
    InvalidRequestRange(value) -> "invalid request range: " <> value
  }
}

fn describe_archive_error(error: ArchiveError) -> String {
  case error {
    InvalidZipArchive(zip_error) ->
      "Invalid ZIP archive: " <> describe_zip_error(zip_error)
    UnsafeArchivePath(path) -> "Unsafe ZIP entry path: " <> path
    UnsupportedZipCompression(method) ->
      "Unsupported ZIP compression method: " <> int.to_string(method)
  }
}

fn describe_zip_error(error: ZipError) -> String {
  case error {
    ArchiveEndedEarly -> "archive data ended before all entries"
    DeflateFailed -> "DEFLATE stream failed"
    EntryNameNotUtf8 -> "entry name is not UTF-8"
    EntryRangesInvalid -> "entry ranges are invalid"
    EntryIntegrityMismatch -> "entry CRC-32 or uncompressed size mismatch"
    InvalidCompressionLevel(_) -> "compression level must be 0 through 9"
    InvalidDeflateOutput -> "DEFLATE output was invalid"
    InvalidStreamOffset -> "invalid stream offset"
    InvalidStreamRemainder -> "invalid stream remainder"
    MissingZipStructure(structure) ->
      zip_structure_name(structure) <> " not found"
    TruncatedZipStructure(structure) ->
      "truncated " <> zip_structure_name(structure)
    InconsistentZipStructure(LocalHeader) ->
      "local and central headers disagree"
    InconsistentZipStructure(structure) ->
      zip_structure_name(structure) <> " is inconsistent"
    UnsupportedEncryption -> "encrypted ZIP entries are unsupported"
  }
}

fn zip_structure_name(structure: ZipStructure) -> String {
  case structure {
    CentralDirectory -> "central directory"
    EndRecord -> "end record"
    EntryName -> "entry name"
    ExtraField -> "extra field"
    LocalHeader -> "local header"
    Zip64EndRecord -> "ZIP64 end record"
    Zip64ExtraField -> "ZIP64 extra field"
    Zip64Locator -> "ZIP64 locator"
  }
}

fn describe_artifact_not_found(
  selector: ArtifactLookup,
  operation: ArtifactOperation,
) -> String {
  case operation, selector {
    GetArtifact, ByName(name) ->
      "Artifact not found for name: "
      <> name
      <> "\n\nPlease ensure that your artifact is not expired and the artifact was uploaded using a compatible version of toolkit/upload-artifact.\n\nFor more information, visit the GitHub Artifacts FAQ: https://github.com/actions/toolkit/blob/main/packages/artifact/docs/faq.md"
    _, ById(id) -> "No artifacts found for ID: " <> int.to_string(id)
    _, ByName(name) -> "Artifact not found for name: " <> name
  }
}

fn describe_unsupported_server(server: context.ServerType) -> String {
  case server {
    context.GHES ->
      "@actions/artifact v2.0.0+, upload-artifact@v4+ and download-artifact@v4+ are not currently supported on GHES."
    context.Gitea ->
      "@actions/artifact v2.0.0+, upload-artifact@v4+ and download-artifact@v4+ are not currently supported on Gitea or Forgejo Actions."
    context.OtherServer(server) ->
      "@actions/artifact v2.0.0+, upload-artifact@v4+ and download-artifact@v4+ are not currently supported on "
      <> server
      <> "."
    context.GitHub ->
      "@actions/artifact v2.0.0+, upload-artifact@v4+ and download-artifact@v4+ are not currently supported on this GitHub server."
  }
}

fn with_target(target: types.RequestTarget, message: String) -> String {
  case target {
    types.ArtifactService(method) ->
      "Failed to "
      <> types.artifact_service_method_name(method)
      <> ": "
      <> message
    types.BlobService(_) -> message
    types.GitHubService(method) ->
      "Failed to "
      <> types.github_service_method_name(method)
      <> ": "
      <> message
  }
}

fn describe_fetch_error(method: Method, error: fetch.FetchError) -> String {
  case error {
    fetch.NetworkError(message) ->
      "Unable to make "
      <> http.method_to_string(method)
      <> " request: "
      <> message
      <> "\nIf you are using self-hosted runners, please make sure your runner has access to all GitHub endpoints: https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners#communication-between-self-hosted-runners-and-github"
    fetch.UnableToReadBody -> "Unable to read response body"
    fetch.InvalidJsonBody -> "Invalid JSON in response body"
  }
}

fn describe_json_error(_error: json.DecodeError) -> String {
  "Invalid JSON response body"
}

fn describe_status(
  target target: types.RequestTarget,
  status status: Int,
  message message: Option(String),
) -> String {
  let base = case target {
    types.ArtifactService(_) ->
      "Failed request: ("
      <> int.to_string(status)
      <> ") "
      <> status_message(status)
    types.BlobService(_) ->
      "Blob request failed: ("
      <> int.to_string(status)
      <> ") "
      <> status_message(status)
    types.GitHubService(_) ->
      "GitHub API request failed: ("
      <> int.to_string(status)
      <> ") "
      <> status_message(status)
  }
  case message {
    None | Some("") -> base
    Some(message) -> base <> ": " <> message
  }
}

fn status_message(status: Int) -> String {
  case status {
    200 -> "OK"
    201 -> "Created"
    204 -> "No Content"
    400 -> "Bad Request"
    401 -> "Unauthorized"
    403 -> "Forbidden"
    404 -> "Not Found"
    409 -> "Conflict"
    429 -> "Too Many Requests"
    500 -> "Internal Server Error"
    502 -> "Bad Gateway"
    503 -> "Service Unavailable"
    504 -> "Gateway Timeout"
    _ -> ""
  }
}

fn describe_system_error(error: stream_error.SystemError) -> String {
  case error {
    stream_error.Other(_, message) -> message
    _ -> "File system error"
  }
}

fn describe_stream_error(error: stream_error.StreamError) -> String {
  case error {
    stream_error.EndOfFile -> "End of file"
    stream_error.InvalidUtf8 -> "Invalid UTF-8"
    stream_error.System(error) -> describe_system_error(error)
  }
}

fn invalid_characters(artifact: Bool) -> String {
  let characters =
    ".\n\nInvalid characters include: Double quote \", Colon :, Less than <, Greater than >, Vertical bar |, Asterisk *, Question mark ?, Carriage return \\r, Line feed \\n"

  let #(target, characters) = case artifact {
    True -> #(
      "the artifact name",
      characters <> ", Backslash \\, Forward slash /",
    )
    False -> #("files that are uploaded", characters)
  }

  characters
  <> "\n\nThese characters are not allowed in "
  <> target
  <> " due to limitations with certain file systems such as NTFS. To maintain file system agnostic behavior, these characters are intentionally not allowed to prevent potential problems with downloads on different file systems."
}

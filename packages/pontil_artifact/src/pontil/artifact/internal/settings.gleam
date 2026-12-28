//// Runtime configuration and constants for artifact operations.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gluri
import pontil
import pontil/artifact/error.{
  type PontilArtifactError, InvalidEnvironmentVariable,
  MissingEnvironmentVariable,
}
import pontil/context
import pontil/platform

pub const upload_chunk_size = 8_388_608

pub const default_upload_concurrency = 5

pub const default_upload_timeout_ms = 300_000

pub const default_max_artifact_count = 1000

pub const default_compression_level = 6

pub const download_attempts = 5

pub const download_retry_ms = 5000

pub const download_chunk_timeout_ms = 30_000

pub const zip_tail_size = 65_633

pub const artifact_page_size = 100

/// Environment-derived settings needed to upload artifact content.
pub type UploadSettings {
  UploadSettings(chunk_size: Int, concurrency: Int, timeout_ms: Int)
}

/// Reads all upload tuning settings once for an upload operation.
pub fn upload_settings() -> Result(UploadSettings, PontilArtifactError) {
  use concurrency <- result.try(upload_concurrency())
  use timeout_ms <- result.try(upload_timeout())
  Ok(UploadSettings(chunk_size: upload_chunk_size, concurrency:, timeout_ms:))
}

/// Returns the Actions runtime token.
pub fn runtime_token() -> Result(String, PontilArtifactError) {
  required_env("ACTIONS_RUNTIME_TOKEN")
}

/// Returns the origin of the Actions results service.
pub fn results_service_url() -> Result(String, PontilArtifactError) {
  use value <- result.try(required_env("ACTIONS_RESULTS_URL"))
  use parsed <- result.try(
    value
    |> gluri.parse
    |> result.replace_error(
      error.configuration(InvalidEnvironmentVariable("ACTIONS_RESULTS_URL")),
    ),
  )
  parsed
  |> gluri.origin
  |> result.replace_error(
    error.configuration(InvalidEnvironmentVariable("ACTIONS_RESULTS_URL")),
  )
}

/// Returns the default artifact download directory.
pub fn github_workspace() -> Result(String, PontilArtifactError) {
  case context.workspace() {
    "" ->
      Error(error.configuration(MissingEnvironmentVariable("GITHUB_WORKSPACE")))
    workspace -> Ok(workspace)
  }
}

/// Returns the configured block-upload concurrency.
pub fn upload_concurrency() -> Result(Int, PontilArtifactError) {
  upload_concurrency_for(platform.cpu_count())
}

/// Returns the configured block-upload concurrency for a CPU count.
pub fn upload_concurrency_for(
  cpu_count: Option(Int),
) -> Result(Int, PontilArtifactError) {
  let cap = case cpu_count {
    Some(count) if count > 4 -> int.min(16 * count, 300)
    _ -> 32
  }

  case pontil.env_get_nonempty("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY") {
    None -> Ok(default_upload_concurrency)
    Some(value) ->
      case int.parse(value) {
        Ok(concurrency) if concurrency >= 1 && concurrency < cap -> {
          pontil.info(
            "Set concurrency based on the value set in ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY.",
          )
          Ok(concurrency)
        }
        Ok(concurrency) if concurrency >= cap -> {
          pontil.info(
            "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY is higher than the cap of "
            <> int.to_string(cap)
            <> " based on the number of cpus. Set it to the maximum value allowed.",
          )
          Ok(cap)
        }
        _ -> invalid_env("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY")
      }
  }
}

/// Returns the upload progress timeout in milliseconds.
pub fn upload_timeout() -> Result(Int, PontilArtifactError) {
  case pontil.env_get_nonempty("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS") {
    None -> Ok(default_upload_timeout_ms)
    Some(value) ->
      case int.parse(value) {
        Ok(timeout) if timeout >= 1 -> Ok(timeout)
        _ -> invalid_env("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS")
      }
  }
}

/// Returns the maximum artifact count for REST list operations.
pub fn max_artifact_count() -> Result(Int, PontilArtifactError) {
  let value =
    pontil.env_get_nonempty("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT")
    |> option.unwrap(int.to_string(default_max_artifact_count))

  case int.parse(value) {
    Ok(count) if count >= 1 -> Ok(count)
    _ -> invalid_env("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT")
  }
}

fn required_env(name: String) -> Result(String, PontilArtifactError) {
  pontil.env_get_nonempty(name)
  |> option.to_result(error.configuration(MissingEnvironmentVariable(name)))
}

fn invalid_env(name: String) -> Result(a, PontilArtifactError) {
  Error(error.configuration(InvalidEnvironmentVariable(name)))
}

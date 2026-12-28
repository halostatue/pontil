//// Runtime-token and signed-URL helpers.

import filepath
import gleam/bit_array
import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gluri
import pontil
import pontil/artifact/error.{
  type PontilArtifactError, InvalidRuntimeTokenClaims, MalformedRuntimeToken,
}
import pontil/artifact/internal/settings

/// Backend identifiers stored in the Actions runtime token.
pub type BackendIds {
  BackendIds(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
  )
}

/// Extracts backend identifiers from the configured Actions runtime token.
pub fn backend_ids() -> Result(BackendIds, PontilArtifactError) {
  use token <- result.try(settings.runtime_token())
  backend_ids_from_token(token)
}

/// Extracts backend identifiers from an Actions runtime token.
pub fn backend_ids_from_token(
  token: String,
) -> Result(BackendIds, PontilArtifactError) {
  use payload <- result.try(jwt_payload(token))
  use scope <- result.try(
    decode.run(payload, scope_decoder())
    |> result.replace_error(error.runtime_token(InvalidRuntimeTokenClaims)),
  )
  use scope <- result.try(
    scope
    |> option.to_result(error.runtime_token(InvalidRuntimeTokenClaims)),
  )
  use ids <- result.try(find_results_scope(string.split(scope, on: " ")))

  pontil.debug("Workflow Run Backend ID: " <> ids.workflow_run_backend_id)
  pontil.debug(
    "Workflow Job Run Backend ID: " <> ids.workflow_job_run_backend_id,
  )
  Ok(ids)
}

/// Registers the decoded and encoded `sig` query value as secrets.
pub fn mask_sig_url(url: String) -> Nil {
  use <- bool.guard(url == "", return: Nil)

  case gluri.parse(url) {
    Error(Nil) -> pontil.debug("Failed to parse URL: " <> url)
    Ok(parsed) ->
      case parsed.scheme, parsed.host, parsed.query {
        Some(_), Some(_), Some(query) -> mask_query_signature(query)
        Some(_), Some(_), None -> Nil
        _, _, _ -> pontil.debug("Failed to parse URL: " <> url)
      }
  }
}

/// Returns a MIME type based on a file extension.
pub fn mime_for_path(path: String) -> String {
  filepath.extension(path)
  |> result.unwrap("")
  |> string.lowercase
  |> extension_to_mime_type
}

/// Registers signed URLs in a Twirp JSON response with the secret masker.
pub fn mask_secret_urls(body: String) -> Nil {
  case json.parse(body, decode.dynamic) {
    Ok(body) -> {
      use <- bool.lazy_guard(
        decode.run(body, decode.dict(decode.string, decode.dynamic))
          |> result.is_error,
        return: fn() { pontil.debug("body is not an object or is null") },
      )

      mask_url_field(body, "signed_upload_url")
      mask_url_field(body, "signed_url")
    }
    _ -> Nil
  }
}

fn mask_query_signature(query: String) -> Nil {
  let signature =
    query
    |> gluri.parse_query
    |> result.try(list.key_find(_, "sig"))

  case signature {
    Error(Nil) | Ok("") -> Nil
    Ok(signature) -> {
      let encoded =
        signature
        |> gluri.percent_encode
        |> string.replace(each: "+", with: "%2B")
      pontil.set_secret(signature)
      pontil.set_secret(encoded)
      Nil
    }
  }
}

fn jwt_payload(token: String) -> Result(Dynamic, PontilArtifactError) {
  case string.split(token, on: ".") {
    [_, payload, _] -> {
      use json_text <- result.try(
        payload
        |> bit_array.base64_url_decode
        |> result.try(bit_array.to_string)
        |> result.replace_error(error.runtime_token(MalformedRuntimeToken)),
      )
      json.parse(json_text, decode.dynamic)
      |> result.replace_error(error.runtime_token(MalformedRuntimeToken))
    }
    _ -> Error(error.runtime_token(MalformedRuntimeToken))
  }
}

fn scope_decoder() -> decode.Decoder(Option(String)) {
  use scope <- decode.optional_field(
    "scp",
    None,
    decode.optional(decode.string),
  )
  decode.success(scope)
}

fn find_results_scope(
  scopes: List(String),
) -> Result(BackendIds, PontilArtifactError) {
  case scopes {
    [] -> Error(error.runtime_token(InvalidRuntimeTokenClaims))
    [scope, ..rest] ->
      case string.split(scope, on: ":") {
        ["Actions.Results", run_id, job_id] ->
          Ok(BackendIds(
            workflow_run_backend_id: run_id,
            workflow_job_run_backend_id: job_id,
          ))
        ["Actions.Results", ..] ->
          Error(error.runtime_token(InvalidRuntimeTokenClaims))
        _ -> find_results_scope(rest)
      }
  }
}

fn mask_url_field(body: Dynamic, name: String) -> Nil {
  let decoder = {
    use url <- decode.optional_field(name, None, decode.optional(decode.string))
    decode.success(url)
  }

  decode.run(body, decoder)
  |> result.map(mask_optional_url)
  |> result.unwrap(Nil)
}

fn mask_optional_url(url: Option(String)) -> Nil {
  option.map(url, mask_sig_url) |> option.unwrap(Nil)
}

fn extension_to_mime_type(extension: String) -> String {
  case extension {
    "7z" -> "application/x-7z-compressed"
    "avi" -> "video/x-msvideo"
    "bmp" -> "image/bmp"
    "css" -> "text/css"
    "csv" -> "text/csv"
    "doc" -> "application/msword"
    "docx" ->
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    "eot" -> "application/vnd.ms-fontobject"
    "flac" -> "audio/flac"
    "gif" -> "image/gif"
    "gz" -> "application/gzip"
    "htm" -> "text/html"
    "html" -> "text/html"
    "ico" -> "image/x-icon"
    "jpeg" -> "image/jpeg"
    "jpg" -> "image/jpeg"
    "js" -> "application/javascript"
    "json" -> "application/json"
    "md" -> "text/markdown"
    "mjs" -> "application/javascript"
    "mov" -> "video/quicktime"
    "mp3" -> "audio/mpeg"
    "mp4" -> "video/mp4"
    "ogg" -> "audio/ogg"
    "otf" -> "font/otf"
    "pdf" -> "application/pdf"
    "png" -> "image/png"
    "ppt" -> "application/vnd.ms-powerpoint"
    "pptx" ->
      "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    "rar" -> "application/vnd.rar"
    "svg" -> "image/svg+xml"
    "tar" -> "application/x-tar"
    "tif" -> "image/tiff"
    "tiff" -> "image/tiff"
    "ttf" -> "font/ttf"
    "txt" -> "text/plain"
    "wasm" -> "application/wasm"
    "wav" -> "audio/wav"
    "webm" -> "video/webm"
    "webp" -> "image/webp"
    "woff" -> "font/woff"
    "woff2" -> "font/woff2"
    "xls" -> "application/vnd.ms-excel"
    "xlsx" ->
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    "xml" -> "text/xml"
    "yaml" -> "application/x-yaml"
    "yml" -> "application/x-yaml"
    "zip" -> "application/zip"
    _ -> "application/octet-stream"
  }
}

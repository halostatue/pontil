//// JSON client for the Actions Results artifact service.

import gleam/bool
import gleam/dynamic/decode
import gleam/fetch
import gleam/http.{type Method, Post}
import gleam/http/request
import gleam/http/response.{type Response}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pontil/artifact/client.{type Client}
import pontil/artifact/error.{
  type PontilArtifactError, ArtifactServiceRejected,
  ArtifactStorageQuotaExceeded, InvalidArtifactServiceUrl, JsonError,
  ResponseDecodeError, UnexpectedStatus,
}
import pontil/artifact/internal/settings
import pontil/artifact/internal/util
import pontil/artifact/types

const service = "github.actions.results.api.v1.ArtifactService"

/// A request to create an artifact.
pub type CreateArtifactRequest {
  CreateArtifactRequest(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    name: String,
    expires_at: Option(String),
    version: Int,
    mime_type: Option(String),
  )
}

/// A response to an artifact creation request.
pub type CreateArtifactResponse {
  CreateArtifactResponse(ok: Bool, signed_upload_url: String)
}

/// A request to finalize an artifact.
pub type FinalizeArtifactRequest {
  FinalizeArtifactRequest(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    name: String,
    size: Int,
    hash: Option(String),
  )
}

/// A response to an artifact finalization request.
pub type FinalizeArtifactResponse {
  FinalizeArtifactResponse(ok: Bool, artifact_id: Int)
}

/// A request to list artifacts.
pub type ListArtifactsRequest {
  ListArtifactsRequest(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    name_filter: Option(String),
    id_filter: Option(Int),
  )
}

/// Artifact metadata returned by the Results service.
pub type Artifact {
  Artifact(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    database_id: Int,
    name: String,
    size: Int,
    created_at: Option(String),
    digest: Option(String),
  )
}

/// A response containing artifacts.
pub type ListArtifactsResponse {
  ListArtifactsResponse(artifacts: List(Artifact))
}

/// A request for a signed artifact download URL.
pub type GetSignedArtifactUrlRequest {
  GetSignedArtifactUrlRequest(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    name: String,
  )
}

/// A signed artifact download URL.
pub type GetSignedArtifactUrlResponse {
  GetSignedArtifactUrlResponse(signed_url: String)
}

/// A request to delete an artifact.
pub type DeleteArtifactRequest {
  DeleteArtifactRequest(
    workflow_run_backend_id: String,
    workflow_job_run_backend_id: String,
    name: String,
  )
}

/// A response to an artifact deletion request.
pub type DeleteArtifactResponse {
  DeleteArtifactResponse(ok: Bool, artifact_id: Int)
}

/// Creates an artifact record and returns its signed upload URL.
pub fn create_artifact(
  client: Client,
  artifact request: CreateArtifactRequest,
) -> Promise(Result(CreateArtifactResponse, PontilArtifactError)) {
  call(
    client,
    types.CreateArtifact,
    encode_create_artifact_request(request),
    create_artifact_response_decoder(),
  )
  |> promise.map(fn(result) {
    use response <- result.try(result)
    use <- bool.guard(response.ok, return: Ok(response))

    Error(error.request(ArtifactServiceRejected(types.CreateArtifact)))
  })
}

/// Finalizes an uploaded artifact.
pub fn finalize_artifact(
  client: Client,
  artifact request: FinalizeArtifactRequest,
) -> Promise(Result(FinalizeArtifactResponse, PontilArtifactError)) {
  call(
    client,
    types.FinalizeArtifact,
    encode_finalize_artifact_request(request),
    finalize_artifact_response_decoder(),
  )
  |> promise.map(fn(result) {
    use response <- result.try(result)
    use <- bool.guard(response.ok, return: Ok(response))

    Error(error.request(ArtifactServiceRejected(types.FinalizeArtifact)))
  })
}

/// Lists artifacts for a workflow job.
pub fn list_artifacts(
  client: Client,
  request: ListArtifactsRequest,
) -> Promise(Result(ListArtifactsResponse, PontilArtifactError)) {
  call(
    client,
    types.ListArtifacts,
    encode_list_artifacts_request(request),
    list_artifacts_response_decoder(),
  )
}

/// Gets a signed URL for downloading an artifact.
pub fn get_signed_artifact_url(
  client: Client,
  request: GetSignedArtifactUrlRequest,
) -> Promise(Result(GetSignedArtifactUrlResponse, PontilArtifactError)) {
  call(
    client,
    types.GetSignedArtifactUrl,
    encode_get_signed_artifact_url_request(request),
    get_signed_artifact_url_response_decoder(),
  )
}

/// Deletes an artifact.
pub fn delete_artifact(
  client: Client,
  artifact request: DeleteArtifactRequest,
) -> Promise(Result(DeleteArtifactResponse, PontilArtifactError)) {
  call(
    client,
    types.DeleteArtifact,
    encode_delete_artifact_request(request),
    delete_artifact_response_decoder(),
  )
}

/// Sends a Twirp request and applies the artifact retry policy.
pub fn request(
  client: Client,
  method: types.ArtifactServiceMethod,
  body: String,
) -> Promise(Result(Response(String), PontilArtifactError)) {
  let target = types.ArtifactService(method)
  case build_request(client.user_agent, method, body) {
    Error(error) -> promise.resolve(Error(error))
    Ok(request) ->
      client.dispatch(
        client:,
        target:,
        request:,
        to_fetch_request: fetch.to_fetch_request,
        options: client.fetch_options(),
        read: fetch.read_text_body,
        classify: classify_response(target, request.method, _),
      )
  }
}

/// Encodes a create request using protobuf JSON field names.
pub fn encode_create_artifact_request(
  request: CreateArtifactRequest,
) -> String {
  []
  |> add_string("workflow_run_backend_id", request.workflow_run_backend_id)
  |> add_string(
    "workflow_job_run_backend_id",
    request.workflow_job_run_backend_id,
  )
  |> add_string("name", request.name)
  |> add_optional_string("expires_at", request.expires_at)
  |> add_int("version", request.version)
  |> add_optional_string("mime_type", request.mime_type)
  |> list.reverse
  |> json.object
  |> json.to_string
}

/// Encodes a finalize request using protobuf JSON field names.
pub fn encode_finalize_artifact_request(
  request: FinalizeArtifactRequest,
) -> String {
  []
  |> add_string("workflow_run_backend_id", request.workflow_run_backend_id)
  |> add_string(
    "workflow_job_run_backend_id",
    request.workflow_job_run_backend_id,
  )
  |> add_string("name", request.name)
  |> add_int64("size", request.size)
  |> add_optional_string("hash", request.hash)
  |> list.reverse
  |> json.object
  |> json.to_string
}

/// Encodes a list request using protobuf JSON field names.
pub fn encode_list_artifacts_request(request: ListArtifactsRequest) -> String {
  []
  |> add_string("workflow_run_backend_id", request.workflow_run_backend_id)
  |> add_string(
    "workflow_job_run_backend_id",
    request.workflow_job_run_backend_id,
  )
  |> add_optional_string("name_filter", request.name_filter)
  |> add_optional_int64("id_filter", request.id_filter)
  |> list.reverse
  |> json.object
  |> json.to_string
}

/// Encodes a signed-URL request using protobuf JSON field names.
pub fn encode_get_signed_artifact_url_request(
  request: GetSignedArtifactUrlRequest,
) -> String {
  []
  |> add_string("workflow_run_backend_id", request.workflow_run_backend_id)
  |> add_string(
    "workflow_job_run_backend_id",
    request.workflow_job_run_backend_id,
  )
  |> add_string("name", request.name)
  |> list.reverse
  |> json.object
  |> json.to_string
}

/// Encodes a delete request using protobuf JSON field names.
pub fn encode_delete_artifact_request(
  request: DeleteArtifactRequest,
) -> String {
  []
  |> add_string("workflow_run_backend_id", request.workflow_run_backend_id)
  |> add_string(
    "workflow_job_run_backend_id",
    request.workflow_job_run_backend_id,
  )
  |> add_string("name", request.name)
  |> list.reverse
  |> json.object
  |> json.to_string
}

fn call(
  client: Client,
  method: types.ArtifactServiceMethod,
  body: String,
  decoder: decode.Decoder(response),
) -> Promise(Result(response, PontilArtifactError)) {
  use response <- promise.try_await(request(client, method, body))

  response.body
  |> json.parse(using: decoder)
  |> result.map_error(fn(json_error) {
    error.request(ResponseDecodeError(method, json_error))
  })
  |> promise.resolve
}

fn build_request(
  user_agent: String,
  method: types.ArtifactServiceMethod,
  body: String,
) -> Result(request.Request(String), PontilArtifactError) {
  use base_url <- result.try(settings.results_service_url())
  use token <- result.try(settings.runtime_token())
  use request <- result.try(
    request.to(
      base_url
      <> "/twirp/"
      <> service
      <> "/"
      <> types.artifact_service_method_name(method),
    )
    |> result.replace_error(error.request(InvalidArtifactServiceUrl(method))),
  )

  request
  |> request.set_method(Post)
  |> request.set_header("content-type", "application/json")
  |> request.set_header("authorization", "Bearer " <> token)
  |> request.set_header("user-agent", user_agent)
  |> request.set_body(body)
  |> Ok
}

fn classify_response(
  target: types.RequestTarget,
  method: Method,
  response: Response(String),
) -> client.Decision(Response(String)) {
  let retry_after = client.retry_after(response)
  use <- bool.guard(
    response.status < 200 || response.status >= 300,
    return: classify_parsed_response(target, method, response, retry_after),
  )
  case json.parse(response.body, decode.dynamic) {
    Error(json_error) -> client.Failure(JsonError(target, method, json_error))
    Ok(_) -> classify_parsed_response(target, method, response, retry_after)
  }
}

fn classify_parsed_response(
  target: types.RequestTarget,
  method: Method,
  response: Response(String),
  retry_after: Option(Int),
) -> client.Decision(Response(String)) {
  util.mask_secret_urls(response.body)
  let message = response_message(response.body)
  use <- bool.guard(
    message
      |> option.map(string.contains(_, "insufficient usage"))
      |> option.unwrap(False),
    return: client.Failure(ArtifactStorageQuotaExceeded),
  )
  use <- bool.guard(
    response.status >= 200 && response.status < 300,
    return: client.Success(response),
  )

  let status_error = UnexpectedStatus(target, method, response.status, message)
  case client.is_retryable_status(response.status) {
    True -> client.Retryable(status_error, retry_after)
    False -> client.Failure(status_error)
  }
}

fn response_message(body: String) -> Option(String) {
  let decoder = {
    use message <- decode.optional_field(
      "msg",
      None,
      decode.optional(decode.string),
    )
    decode.success(message)
  }
  json.parse(body, decoder)
  |> result.unwrap(None)
}

fn create_artifact_response_decoder() -> decode.Decoder(CreateArtifactResponse) {
  use ok <- decode.optional_field("ok", False, decode.bool)
  use snake <- decode.optional_field(
    "signed_upload_url",
    None,
    decode.optional(decode.string),
  )
  use camel <- decode.optional_field(
    "signedUploadUrl",
    None,
    decode.optional(decode.string),
  )
  decode.success(CreateArtifactResponse(
    ok:,
    signed_upload_url: snake
      |> option.or(camel)
      |> option.unwrap(""),
  ))
}

fn finalize_artifact_response_decoder() -> decode.Decoder(
  FinalizeArtifactResponse,
) {
  use ok <- decode.optional_field("ok", False, decode.bool)
  use artifact_id <- int64_field("artifact_id")
  decode.success(FinalizeArtifactResponse(ok:, artifact_id:))
}

fn list_artifacts_response_decoder() -> decode.Decoder(ListArtifactsResponse) {
  use artifacts <- decode.optional_field(
    "artifacts",
    [],
    decode.list(of: artifact_decoder()),
  )
  decode.success(ListArtifactsResponse(artifacts:))
}

fn artifact_decoder() -> decode.Decoder(Artifact) {
  use workflow_run_backend_id <- decode.optional_field(
    "workflow_run_backend_id",
    "",
    decode.string,
  )
  use workflow_job_run_backend_id <- decode.optional_field(
    "workflow_job_run_backend_id",
    "",
    decode.string,
  )
  use database_id <- int64_field("database_id")
  use name <- decode.optional_field("name", "", decode.string)
  use size <- int64_field("size")
  use created_at <- decode.optional_field(
    "created_at",
    None,
    decode.optional(decode.string),
  )
  use digest <- decode.optional_field(
    "digest",
    None,
    decode.optional(decode.string),
  )
  decode.success(Artifact(
    workflow_run_backend_id:,
    workflow_job_run_backend_id:,
    database_id:,
    name:,
    size:,
    created_at:,
    digest:,
  ))
}

fn get_signed_artifact_url_response_decoder() -> decode.Decoder(
  GetSignedArtifactUrlResponse,
) {
  use signed_url <- decode.optional_field("signed_url", "", decode.string)
  decode.success(GetSignedArtifactUrlResponse(signed_url:))
}

fn delete_artifact_response_decoder() -> decode.Decoder(DeleteArtifactResponse) {
  use ok <- decode.optional_field("ok", False, decode.bool)
  use artifact_id <- int64_field("artifact_id")
  decode.success(DeleteArtifactResponse(ok:, artifact_id:))
}

fn int64_field(
  name: String,
  next: fn(Int) -> decode.Decoder(value),
) -> decode.Decoder(value) {
  use value <- decode.optional_field(name, 0, int64_value())
  next(value)
}

fn int64_value() -> decode.Decoder(Int) {
  use value <- decode.then(decode.string)
  case int.parse(value) {
    Ok(value) -> decode.success(value)
    Error(Nil) -> decode.failure(0, "Int64")
  }
}

fn add_string(
  fields: List(#(String, json.Json)),
  name: String,
  value: String,
) -> List(#(String, json.Json)) {
  case value {
    "" -> fields
    _ -> [#(name, json.string(value)), ..fields]
  }
}

fn add_optional_string(
  fields: List(#(String, json.Json)),
  name: String,
  value: Option(String),
) -> List(#(String, json.Json)) {
  case value {
    None -> fields
    Some(value) -> [#(name, json.string(value)), ..fields]
  }
}

fn add_int(
  fields: List(#(String, json.Json)),
  name: String,
  value: Int,
) -> List(#(String, json.Json)) {
  case value {
    0 -> fields
    _ -> [#(name, json.int(value)), ..fields]
  }
}

fn add_int64(
  fields: List(#(String, json.Json)),
  name: String,
  value: Int,
) -> List(#(String, json.Json)) {
  case value {
    0 -> fields
    _ -> [#(name, json.string(int.to_string(value))), ..fields]
  }
}

fn add_optional_int64(
  fields: List(#(String, json.Json)),
  name: String,
  value: Option(Int),
) -> List(#(String, json.Json)) {
  case value {
    None -> fields
    Some(value) -> [#(name, json.string(int.to_string(value))), ..fields]
  }
}

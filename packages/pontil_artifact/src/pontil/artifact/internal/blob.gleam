//// Azure block blob requests for artifact uploads.

import gleam/bit_array
import gleam/bool
import gleam/fetch
import gleam/http.{type Method, Put}
import gleam/http/request
import gleam/http/response.{type Response}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri.{Uri}
import gluri
import pontil
import pontil/artifact/client.{type Client}
import pontil/artifact/error.{type PontilArtifactError}
import pontil/artifact/types

/// A committed Azure block.
pub type Block {
  Block(index: Int, id: String, size: Int)
}

/// Uploads one block, retrying transient failures.
pub fn put_block(
  client: Client,
  url: String,
  index: Int,
  bytes: BitArray,
) -> Promise(Result(Block, PontilArtifactError)) {
  let method = types.PutBlock
  let target = types.BlobService(method)
  let id = block_id(index)
  use url <- pontil.try_sync(
    operation_url(url:, method:, op: [
      #("comp", "block"),
      #("blockid", id),
    ]),
  )
  use request <- pontil.try_sync(build_bits_request(
    client.user_agent,
    url,
    method,
    bytes,
  ))
  client.dispatch(
    client:,
    target:,
    request:,
    to_fetch_request: fetch.bitarray_request_to_fetch_request,
    options: client.fetch_options(),
    read: fetch.read_text_body,
    classify: classify_response(
      target,
      request.method,
      Block(index:, id:, size: bit_array.byte_size(bytes)),
      _,
    ),
  )
}

/// Commits uploaded blocks in the supplied order.
pub fn commit_blocks(
  client: Client,
  url: String,
  blocks: List(Block),
  content_type: String,
) -> Promise(Result(Nil, PontilArtifactError)) {
  let method = types.PutBlockList
  let target = types.BlobService(method)
  let body = block_list_xml(blocks)
  use url <- pontil.try_sync(
    operation_url(url:, method:, op: [#("comp", "blocklist")]),
  )
  use request <- pontil.try_sync(build_block_list_request(
    client.user_agent,
    url,
    method,
    body,
    content_type,
  ))
  client.dispatch(
    client:,
    target:,
    request:,
    to_fetch_request: fetch.to_fetch_request,
    options: client.fetch_options(),
    read: fetch.read_text_body,
    classify: classify_response(target, request.method, Nil, _),
  )
}

/// Returns a fixed-width Azure block identifier.
pub fn block_id(index: Int) -> String {
  index
  |> int.to_string
  |> string.pad_start(to: 8, with: "0")
  |> bit_array.from_string
  |> bit_array.base64_encode(True)
}

fn build_bits_request(
  user_agent: String,
  url: String,
  method: types.BlobServiceMethod,
  bytes: BitArray,
) -> Result(request.Request(BitArray), PontilArtifactError) {
  use request <- result.try(
    request.to(url)
    |> result.replace_error(error.request(error.InvalidBlobUrl(method))),
  )
  request
  |> request.set_method(Put)
  |> request.set_header("content-type", "application/octet-stream")
  |> request.set_header("user-agent", user_agent)
  |> request.set_body(bytes)
  |> Ok
}

fn build_block_list_request(
  user_agent: String,
  url: String,
  method: types.BlobServiceMethod,
  body: String,
  content_type: String,
) -> Result(request.Request(String), PontilArtifactError) {
  use request <- result.try(
    request.to(url)
    |> result.replace_error(error.request(error.InvalidBlobUrl(method))),
  )
  request
  |> request.set_method(Put)
  |> request.set_header("content-type", "application/xml")
  |> request.set_header("x-ms-blob-content-type", content_type)
  |> request.set_header("user-agent", user_agent)
  |> request.set_body(body)
  |> Ok
}

fn classify_response(
  target: types.RequestTarget,
  method: Method,
  value: value,
  response: Response(String),
) -> client.Decision(value) {
  use <- bool.guard(
    response.status >= 200 && response.status < 300,
    return: client.Success(value),
  )
  let status_error =
    error.UnexpectedStatus(
      target,
      method,
      response.status,
      response_message(response.body),
    )
  case client.is_retryable_status(response.status) {
    True -> client.Retryable(status_error, None)
    False -> client.Failure(status_error)
  }
}

fn block_list_xml(blocks: List(Block)) -> String {
  blocks
  |> list.map(fn(block) { "<Latest>" <> block.id <> "</Latest>" })
  |> string.join(with: "")
  |> fn(entries) {
    "<?xml version=\"1.0\" encoding=\"utf-8\"?><BlockList>"
    <> entries
    <> "</BlockList>"
  }
}

fn operation_url(
  url url: String,
  method method: types.BlobServiceMethod,
  op operation: List(#(String, String)),
) -> Result(String, PontilArtifactError) {
  use parsed <- result.try(
    gluri.parse(url)
    |> result.replace_error(error.request(error.InvalidBlobUrl(method))),
  )
  use query <- result.try(
    parsed.query
    |> option.unwrap("")
    |> gluri.parse_query
    |> result.replace_error(error.request(error.InvalidBlobQuery(method))),
  )
  let query =
    query
    |> list.filter(keep_sas_parameter)
    |> list.append(operation)
    |> gluri.query_to_string

  Uri(..parsed, query: Some(query))
  |> gluri.to_string
  |> Ok
}

fn keep_sas_parameter(parameter: #(String, String)) -> Bool {
  let name = string.lowercase(parameter.0)
  !list.contains(["comp", "blockid"], name)
}

fn response_message(body: String) -> Option(String) {
  case body {
    "" -> None
    body -> Some(body)
  }
}

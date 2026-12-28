import envoy
import gleam/bit_array
import gleam/fetch
import gleam/javascript/promise
import gleam/list
import gleam/result
import gleam/string
import pontil/artifact/client
import simplifile

pub type Counter

pub fn new_counter() -> Counter {
  do_new_counter()
}

pub fn next(counter: Counter) -> Int {
  do_next(counter)
}

pub fn can_create_symlinks() -> Bool {
  do_can_create_symlinks()
}

pub fn create_symlink(target: String, path: String) -> Bool {
  do_create_symlink(target, path)
}

pub fn range_response(
  bytes: BitArray,
  range: String,
  content_type: String,
) -> fetch.FetchResponse {
  do_range_response(bytes, range, content_type)
}

pub fn range_response_without_etag(
  bytes: BitArray,
  range: String,
  content_type: String,
) -> fetch.FetchResponse {
  do_range_response_without_etag(bytes, range, content_type)
}

pub fn failing_range_response(
  bytes: BitArray,
  range: String,
  content_type: String,
  count: Int,
) -> fetch.FetchResponse {
  do_failing_range_response(bytes, range, content_type, count)
}

pub fn stalled_response() -> fetch.FetchResponse {
  do_stalled_response()
}

pub fn failing_response(
  status status: Int,
  headers headers: List(#(String, String)),
  body body: String,
) -> fetch.FetchResponse {
  do_failing_response(status, headers, body)
}

pub const temp_directory = "test/_temp"

pub fn runtime_token() -> String {
  let header = bit_array.from_string("{}") |> bit_array.base64_url_encode(False)
  let payload =
    bit_array.from_string(
      "{\"scp\":\"Actions.Results:run-backend-id:job-backend-id\"}",
    )
    |> bit_array.base64_url_encode(False)
  header <> "." <> payload <> ".signature"
}

// Every variable that the package reads or that a test sets. Tests share one process, so a
// test that leaves one of these set changes the result of whichever test runs next, and
// the order differs between runtimes.
const env_vars = [
  "ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT", "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY",
  "ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", "ACTIONS_ORCHESTRATION_ID",
  "ACTIONS_RESULTS_URL", "ACTIONS_RUNTIME_TOKEN", "GITEA_ACTIONS",
  "GITEA_API_URL", "GITEA_SERVER_URL", "GITHUB_API_URL", "GITHUB_RETENTION_DAYS",
  "GITHUB_SERVER_URL", "GITHUB_WORKSPACE",
]

/// Unsets every environment variable that the package reads. Call it first in every test.
pub fn clean_environment() -> Nil {
  unset_all(env_vars)
}

fn unset_all(vars: List(String)) -> Nil {
  case vars {
    [] -> Nil
    [name, ..rest] -> {
      envoy.unset(name)
      unset_all(rest)
    }
  }
}

pub fn prepare_environment(token: String, results_url: String) -> Nil {
  clean_environment()
  envoy.set("ACTIONS_RUNTIME_TOKEN", token)
  envoy.set("ACTIONS_RESULTS_URL", results_url)
}

pub fn response(
  status status: Int,
  headers headers: List(#(String, String)),
  body body: String,
) -> fetch.FetchResponse {
  fetch_response(status, headers, body)
}

pub fn sender(
  status status: Int,
  headers headers: List(#(String, String)),
  body body: String,
) -> client.RawSend {
  fn(_) { promise.resolve(Ok(response(status:, headers:, body:))) }
}

pub fn request_url(request: fetch.FetchRequest) -> String {
  do_request_url(request)
}

pub fn request_path(request: fetch.FetchRequest) -> String {
  do_request_path(request)
}

pub fn request_query(request: fetch.FetchRequest) -> String {
  do_request_query(request)
}

pub fn request_method(request: fetch.FetchRequest) -> String {
  do_request_method(request)
}

pub fn request_redirect(request: fetch.FetchRequest) -> String {
  do_request_redirect(request)
}

pub fn request_header(request: fetch.FetchRequest, name: String) -> String {
  do_request_header(request, name)
}

pub fn request_body(request: fetch.FetchRequest) -> promise.Promise(String) {
  do_request_body(request)
}

pub fn request_body_size(request: fetch.FetchRequest) -> promise.Promise(Int) {
  do_request_body_size(request)
}

pub fn count_line(output: String, line: String) -> Int {
  output
  |> string.split(on: "\n")
  |> list.count(fn(value) { value == line })
}

pub fn reset_temp_directory() -> Result(Nil, simplifile.FileError) {
  let _deleted = simplifile.delete(temp_directory)
  simplifile.create_directory_all(temp_directory)
}

pub fn delete_temp_directory() -> Nil {
  let _deleted = simplifile.delete(temp_directory)
  Nil
}

pub fn test_zip(path: String) -> Int {
  do_test_zip(path)
}

pub fn extract_zip(path: String, directory: String) -> Int {
  do_extract_zip(path, directory)
}

pub fn mutate_zip(bytes: BitArray, mode: String) -> BitArray {
  do_mutate_zip(bytes, mode)
  |> bit_array.base64_decode
  |> result.unwrap(<<>>)
}

pub fn zip_one(
  name: String,
  contents: String,
  deflate: Bool,
  zip64: Bool,
) -> BitArray {
  do_zip_one(name, contents, deflate, zip64)
  |> bit_array.base64_decode
  |> result.unwrap(<<>>)
}

@external(javascript, "./test_support_ffi.mjs", "newCounter")
fn do_new_counter() -> Counter

@external(javascript, "./test_support_ffi.mjs", "canCreateSymlinks")
fn do_can_create_symlinks() -> Bool

@external(javascript, "./test_support_ffi.mjs", "createSymlink")
fn do_create_symlink(target: String, path: String) -> Bool

@external(javascript, "./test_support_ffi.mjs", "next")
fn do_next(counter: Counter) -> Int

@external(javascript, "./test_support_ffi.mjs", "rangeResponse")
fn do_range_response(
  bytes: BitArray,
  range: String,
  content_type: String,
) -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "rangeResponseWithoutEtag")
fn do_range_response_without_etag(
  bytes: BitArray,
  range: String,
  content_type: String,
) -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "failingRangeResponse")
fn do_failing_range_response(
  bytes: BitArray,
  range: String,
  content_type: String,
  count: Int,
) -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "stalledResponse")
fn do_stalled_response() -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "failingResponse")
fn do_failing_response(
  status: Int,
  headers: List(#(String, String)),
  body: String,
) -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "testZip")
fn do_test_zip(path: String) -> Int

@external(javascript, "./test_support_ffi.mjs", "extractZip")
fn do_extract_zip(path: String, directory: String) -> Int

@external(javascript, "./test_support_ffi.mjs", "mutateZip")
fn do_mutate_zip(bytes: BitArray, mode: String) -> String

@external(javascript, "./test_support_ffi.mjs", "zipOne")
fn do_zip_one(
  name: String,
  contents: String,
  deflate: Bool,
  zip64: Bool,
) -> String

@external(javascript, "./test_support_ffi.mjs", "fetchResponse")
fn fetch_response(
  status: Int,
  headers: List(#(String, String)),
  body: String,
) -> fetch.FetchResponse

@external(javascript, "./test_support_ffi.mjs", "requestUrl")
fn do_request_url(request: fetch.FetchRequest) -> String

@external(javascript, "./test_support_ffi.mjs", "requestPath")
fn do_request_path(request: fetch.FetchRequest) -> String

@external(javascript, "./test_support_ffi.mjs", "requestQuery")
fn do_request_query(request: fetch.FetchRequest) -> String

@external(javascript, "./test_support_ffi.mjs", "requestMethod")
fn do_request_method(request: fetch.FetchRequest) -> String

@external(javascript, "./test_support_ffi.mjs", "requestRedirect")
fn do_request_redirect(request: fetch.FetchRequest) -> String

@external(javascript, "./test_support_ffi.mjs", "requestHeader")
fn do_request_header(request: fetch.FetchRequest, name: String) -> String

@external(javascript, "./test_support_ffi.mjs", "requestBody")
fn do_request_body(request: fetch.FetchRequest) -> promise.Promise(String)

@external(javascript, "./test_support_ffi.mjs", "requestBodySize")
fn do_request_body_size(request: fetch.FetchRequest) -> promise.Promise(Int)

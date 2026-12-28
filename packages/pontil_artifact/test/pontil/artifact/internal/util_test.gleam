import gleam/bit_array
import gleam/list
import gleam/string
import pontil
import pontil/artifact
import pontil/artifact/error
import pontil/artifact/internal/util
import take

fn token(scope: String) -> String {
  let header = bit_array.from_string("{}") |> bit_array.base64_url_encode(False)
  let payload =
    bit_array.from_string("{\"scp\":\"" <> scope <> "\"}")
    |> bit_array.base64_url_encode(False)
  header <> "." <> payload <> ".signature"
}

pub fn extracts_backend_ids_test() {
  let value =
    token("Actions.ExampleScope Actions.Results:run-backend-id:job-backend-id")
  let #(result, output) =
    take.with_stdout(fn() { util.backend_ids_from_token(value) })

  assert Ok(util.BackendIds(
      workflow_run_backend_id: "run-backend-id",
      workflow_job_run_backend_id: "job-backend-id",
    ))
    == result
  assert "::debug::Workflow Run Backend ID: run-backend-id\n::debug::Workflow Job Run Backend ID: job-backend-id\n"
    == output
}

pub fn rejects_missing_or_malformed_results_scope_test() {
  assert Error(error.RuntimeToken(error.InvalidRuntimeTokenClaims))
    == util.backend_ids_from_token(token("Actions.ExampleScope"))
  assert Error(error.RuntimeToken(error.InvalidRuntimeTokenClaims))
    == util.backend_ids_from_token(token("Actions.Results:run-only"))
}

pub fn rejects_invalid_jwt_and_missing_scope_claim_test() {
  assert Error(error.RuntimeToken(error.MalformedRuntimeToken))
    == util.backend_ids_from_token("not-a-jwt")
  let payload =
    bit_array.from_string("{}")
    |> bit_array.base64_url_encode(False)
  assert Error(error.RuntimeToken(error.InvalidRuntimeTokenClaims))
    == util.backend_ids_from_token("header." <> payload <> ".signature")

  let invalid_json =
    bit_array.from_string("not-json")
    |> bit_array.base64_url_encode(False)
  assert Error(error.RuntimeToken(error.MalformedRuntimeToken))
    == util.backend_ids_from_token("header." <> invalid_json <> ".signature")
}

pub fn runtime_token_errors_describe_toolkit_failures_test() {
  assert "Invalid token specified"
    == artifact.describe_error(error.RuntimeToken(error.MalformedRuntimeToken))
  assert "Failed to get backend IDs: The provided JWT token is invalid and/or missing claims"
    == artifact.describe_error(error.RuntimeToken(
      error.InvalidRuntimeTokenClaims,
    ))
}

pub fn masks_decoded_and_encoded_signature_test() {
  let signature = "abc/+= value"
  util.mask_sig_url(
    "https://example.test/file?se=later&sig=abc%2F%2B%3D%20value&sp=r",
  )
  assert "***" == pontil.mask_secrets(signature)
  assert "***" == pontil.mask_secrets("abc%2F%2B%3D%20value")
}

pub fn masks_both_signed_url_response_fields_test() {
  util.mask_secret_urls(
    "{\"signed_upload_url\":\"https://up.example?sig=upload%2Fsecret\",\"signed_url\":\"https://down.example?sig=download%2Bsecret\"}",
  )
  assert "***" == pontil.mask_secrets("upload/secret")
  assert "***" == pontil.mask_secrets("download+secret")
}

pub fn ignores_urls_without_signatures_and_invalid_values_test() {
  util.mask_sig_url("")
  util.mask_sig_url("https://example.test/file?se=later")
  let output = take.capture_stdout(fn() { util.mask_secret_urls("null") })
  assert string.contains(output, "body is not an object or is null")
  util.mask_secret_urls("{\"signed_url\":42}")
  util.mask_secret_urls(
    "{\"signed_upload_url\":42,\"signed_url\":\"https://example.test?sig=valid-sibling\"}",
  )
  assert "***" == pontil.mask_secrets("valid-sibling")
}

pub fn masks_all_supported_signature_forms_test() {
  [
    #(
      "https://example.com/?param1=value1&sig=middle-12345&param2=value2",
      "middle-12345",
      "middle-12345",
    ),
    #(
      "https://example.com/?sig=fragment-12345#fragment",
      "fragment-12345",
      "fragment-12345",
    ),
    #("https://example.com/?sig=slash/123", "slash/123", "slash%2F123"),
    #("https://example.com/?sig=plus+123", "plus 123", "plus%20123"),
    #("https://example.com/?sig=equals=123", "equals=123", "equals%3D123"),
    #(
      "https://example.com/?sig=encoded%2F123%3D",
      "encoded/123=",
      "encoded%2F123%3D",
    ),
    #(
      "https://example.com/file?sig=azure%2F%2Fsignature%3D&se=later",
      "azure//signature=",
      "azure%2F%2Fsignature%3D",
    ),
    #(
      "https://example.com/?sig=multiple/a+b=c&other=value",
      "multiple/a b=c",
      "multiple%2Fa%20b%3Dc",
    ),
  ]
  |> list.each(fn(item) {
    util.mask_sig_url(item.0)
    assert "***" == pontil.mask_secrets(item.1)
    assert "***" == pontil.mask_secrets(item.2)
  })
}

pub fn masks_each_signed_url_field_independently_test() {
  util.mask_secret_urls(
    "{\"signed_upload_url\":\"https://upload.example?sig=only-upload\"}",
  )
  util.mask_secret_urls(
    "{\"signed_url\":\"https://download.example?sig=only-download\"}",
  )
  assert "***" == pontil.mask_secrets("only-upload")
  assert "***" == pontil.mask_secrets("only-download")
}

pub fn returns_known_mime_types_case_insensitively_test() {
  assert "text/plain" == util.mime_for_path("file.txt")
  assert "image/jpeg" == util.mime_for_path("photo.JPEG")
  assert "application/zip" == util.mime_for_path("archive.zip")
  assert "application/x-yaml" == util.mime_for_path("workflow.yml")
}

pub fn returns_octet_stream_for_unknown_or_missing_extension_test() {
  assert "application/octet-stream" == util.mime_for_path("file.unknown")
  assert "application/octet-stream" == util.mime_for_path("Makefile")
}

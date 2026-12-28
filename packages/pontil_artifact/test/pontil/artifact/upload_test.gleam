import envoy
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/javascript/promise
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/error as artifact_error
import pontil/artifact/internal/blob
import pontil/artifact/test_support
import pontil/artifact/types
import simplifile
import take
import take_promise

fn prepare_environment() {
  test_support.prepare_environment(
    test_support.runtime_token(),
    "https://results.example.test",
  )
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY", "2")
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", "1000")
  envoy.unset("GITHUB_RETENTION_DAYS")
  let assert Ok(Nil) = test_support.reset_temp_directory()
  Nil
}

fn digest(bytes: BitArray) -> String {
  crypto.hash(crypto.Sha256, bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn text_sender(
  expected_size: Int,
  expected_digest: String,
  expected_blocks: String,
) -> client.RawSend {
  fn(request) {
    use body <- promise.map(test_support.request_body(request))
    case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/CreateArtifact" -> {
        assert string.contains(body, "\"name\":\"raw.txt\"")
        assert string.contains(body, "\"version\":7")
        assert string.contains(body, "\"mime_type\":\"text/plain\"")
        Ok(test_support.response(
          status: 200,
          headers: [],
          body: "{\"ok\":true,\"signed_upload_url\":\"https://blob.example/container/raw.txt?sig=upload-secret\"}",
        ))
      }
      "/twirp/github.actions.results.api.v1.ArtifactService/FinalizeArtifact" -> {
        assert string.contains(
          body,
          "\"size\":\"" <> int.to_string(expected_size) <> "\"",
        )
        assert string.contains(
          body,
          "\"hash\":\"sha256:" <> expected_digest <> "\"",
        )
        Ok(test_support.response(
          status: 200,
          headers: [],
          body: "{\"ok\":true,\"artifact_id\":\"42\"}",
        ))
      }
      "/container/raw.txt" -> {
        assert "sig=upload-secret&comp=blocklist"
          == test_support.request_query(request)
        assert expected_blocks == body
        assert "text/plain"
          == test_support.request_header(request, "x-ms-blob-content-type")
        Ok(test_support.response(status: 201, headers: [], body: ""))
      }
      _ ->
        Ok(test_support.response(
          status: 500,
          headers: [],
          body: "unexpected request",
        ))
    }
  }
}

fn binary_sender() -> client.RawSend {
  fn(request) {
    use size <- promise.await(test_support.request_body_size(request))
    let wait = case size == 1 {
      True -> 0
      False -> 5
    }
    assert test_support.request_path(request) == "/container/raw.txt"
    assert string.contains(test_support.request_query(request), "comp=block")
    use _ <- promise.await(promise.wait(wait))
    promise.resolve(
      Ok(test_support.response(status: 201, headers: [], body: "")),
    )
  }
}

fn combined_sender(
  text: client.RawSend,
  bits: client.RawSend,
) -> client.RawSend {
  fn(request) {
    let query = test_support.request_query(request)
    case
      string.contains(query, "comp=block")
      && !string.contains(query, "comp=blocklist")
    {
      True -> bits(request)
      False -> text(request)
    }
  }
}

pub fn uploads_raw_file_in_order_with_hash_and_progress_test() {
  prepare_environment()
  let bytes =
    "a"
    |> string.repeat(8_388_609)
    |> bit_array.from_string
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/raw.txt", bytes)
  let expected_digest = digest(bytes)
  let first = blob.block_id(0)
  let second = blob.block_id(1)
  let block_list =
    "<?xml version=\"1.0\" encoding=\"utf-8\"?><BlockList><Latest>"
    <> first
    <> "</Latest><Latest>"
    <> second
    <> "</Latest></BlockList>"
  let base = client.new()
  let config =
    base
    |> client.raw_send(with: combined_sender(
      text_sender(8_388_609, expected_digest, block_list),
      binary_sender(),
    ))
  let upload =
    artifact.upload_request("ignored-name", ["raw.txt"], "test/_temp")
    |> artifact.upload_create_archive(False)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() { artifact.dispatch_upload(upload, config) }),
  )
  assert Ok(types.UploadArtifactResponse(
      id: 42,
      size: 8_388_609,
      digest: expected_digest,
    ))
    == result
  assert string.contains(output, "Artifact name is valid!")
  assert string.contains(output, "Beginning upload of artifact content")
  assert string.contains(output, "Uploaded bytes 1")
  assert string.contains(output, "Uploaded bytes 8388609")
  assert string.contains(output, "Finished uploading artifact content")
  assert string.contains(
    output,
    "SHA256 digest of uploaded artifact is " <> expected_digest,
  )
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn uploads_streamed_archive_test() {
  prepare_environment()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/archive")
  let assert Ok(Nil) =
    simplifile.write("test/_temp/archive/one.txt", "archived content")
  let sender = fn(request) {
    use body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/CreateArtifact" -> {
        assert string.contains(body, "\"name\":\"archive\"")
        assert string.contains(body, "\"mime_type\":\"application/zip\"")
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"ok\":true,\"signed_upload_url\":\"https://blob.example/container/archive.zip?sig=archive-signature\"}",
        )
      }
      "/twirp/github.actions.results.api.v1.ArtifactService/FinalizeArtifact" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"ok\":true,\"artifact_id\":\"42\"}",
        )
      "/container/archive.zip" ->
        test_support.response(status: 201, headers: [], body: "")
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    Ok(response)
  }
  let config = client.new() |> client.raw_send(with: sender)
  let request =
    artifact.upload_request("archive", ["one.txt"], "test/_temp/archive")
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() { artifact.dispatch_upload(request, config) }),
  )
  let assert Ok(response) = result
  assert 42 == response.id
  assert response.size > 0
  assert string.contains(output, "Finished uploading artifact content")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn invalid_upload_environment_fails_before_blob_requests_test() {
  prepare_environment()
  let assert Ok(Nil) = simplifile.write("test/_temp/raw.txt", "content")
  let counter = test_support.new_counter()
  let config =
    client.new()
    |> client.raw_send(with: fn(_) {
      let _ = test_support.next(counter)
      promise.resolve(
        Ok(test_support.response(status: 500, headers: [], body: "unexpected")),
      )
    })
  let upload =
    artifact.upload_request("ignored-name", ["raw.txt"], "test/_temp")
    |> artifact.upload_create_archive(False)

  ["0", "-1", "invalid"]
  |> run_invalid_timeout_values(config, upload, counter)
}

fn run_invalid_timeout_values(
  values: List(String),
  config: client.Client,
  upload: artifact.UploadRequest,
  counter: test_support.Counter,
) -> promise.Promise(Nil) {
  case values {
    [] -> {
      assert 0 == test_support.next(counter)
      test_support.delete_temp_directory()
      promise.resolve(Nil)
    }
    [value, ..rest] -> {
      envoy.set("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", value)
      use #(result, output) <- promise.await(
        take_promise.with_stdout(fn() {
          artifact.dispatch_upload(upload, config)
        }),
      )
      assert Error(
          artifact_error.configuration(
            artifact_error.InvalidEnvironmentVariable(
              "ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS",
            ),
          ),
        )
        == result
      assert string.contains(output, "Artifact name is valid!")
      assert string.contains(
        output,
        "Set concurrency based on the value set in ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY.",
      )
      run_invalid_timeout_values(rest, config, upload, counter)
    }
  }
}

pub fn upload_progress_timeout_fails_stalled_upload_test() {
  prepare_environment()
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", "1")
  let bytes = bit_array.from_string("stalled")
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/raw.txt", bytes)
  let text_send = fn(request) {
    case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/CreateArtifact" ->
        promise.resolve(
          Ok(test_support.response(
            status: 200,
            headers: [],
            body: "{\"ok\":true,\"signed_upload_url\":\"https://blob.example/container/raw.txt?sig=upload-secret\"}",
          )),
        )
      _ ->
        promise.resolve(
          Ok(test_support.response(
            status: 500,
            headers: [],
            body: "unexpected request",
          )),
        )
    }
  }
  let bits_send = fn(_) {
    use _ <- promise.map(promise.wait(25))
    Ok(test_support.response(status: 201, headers: [], body: ""))
  }
  let config =
    client.new()
    |> client.raw_send(with: combined_sender(text_send, bits_send))
  let upload =
    artifact.upload_request("ignored-name", ["raw.txt"], "test/_temp")
    |> artifact.upload_create_archive(False)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() { artifact.dispatch_upload(upload, config) }),
  )
  assert Error(artifact_error.Transfer(artifact_error.UploadStalled)) == result
  assert string.contains(output, "Beginning upload of artifact content")
  assert !string.contains(output, "Finished uploading artifact content")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

fn run_upload_for_retention(
  maximum: Option(String),
  configure: fn(artifact.UploadRequest) -> artifact.UploadRequest,
) -> promise.Promise(#(String, String)) {
  prepare_environment()
  case maximum {
    Some(value) -> envoy.set("GITHUB_RETENTION_DAYS", value)
    None -> Nil
  }
  let assert Ok(Nil) = simplifile.write("test/_temp/raw.txt", "content")
  let #(captured, resolve) = promise.start()
  let sender = fn(request) {
    use body <- promise.await(test_support.request_body(request))
    case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/CreateArtifact" -> {
        resolve(body)
        promise.resolve(
          Ok(test_support.response(
            status: 200,
            headers: [],
            body: "{\"ok\":true,\"signed_upload_url\":\"https://blob.example/container/raw.txt?sig=upload-secret\"}",
          )),
        )
      }
      "/twirp/github.actions.results.api.v1.ArtifactService/FinalizeArtifact" ->
        promise.resolve(
          Ok(test_support.response(
            status: 200,
            headers: [],
            body: "{\"ok\":true,\"artifact_id\":\"42\"}",
          )),
        )
      "/container/raw.txt" ->
        promise.resolve(
          Ok(test_support.response(status: 201, headers: [], body: "")),
        )
      _ ->
        promise.resolve(
          Ok(test_support.response(
            status: 500,
            headers: [],
            body: "unexpected request",
          )),
        )
    }
  }
  let config = client.new() |> client.raw_send(with: sender)
  let base =
    artifact.upload_request("ignored-name", ["raw.txt"], "test/_temp")
    |> artifact.upload_create_archive(False)
  let #(request, setter_output) = take.with_stdout(fn() { configure(base) })
  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() { artifact.dispatch_upload(request, config) }),
  )
  let assert Ok(_) = result
  use body <- promise.await(captured)
  promise.resolve(#(body, setter_output))
}

fn expiration_from_body(body: String) -> Option(String) {
  let decoder = {
    use expires_at <- decode.optional_field(
      "expires_at",
      None,
      decode.optional(decode.string),
    )
    decode.success(expires_at)
  }
  json.parse(body, decoder) |> result.unwrap(None)
}

fn assert_expiration_days(body: String, days: Int) {
  let assert Some(value) = expiration_from_body(body)
  let assert Ok(actual) = timestamp.parse_rfc3339(value)
  let expected =
    timestamp.system_time()
    |> timestamp.add(duration.seconds(days * 86_400))
  let tolerance = duration.seconds(5)
  let lower = timestamp.subtract(expected, tolerance)
  let upper = timestamp.add(expected, tolerance)
  assert timestamp.compare(actual, lower) != order.Lt
  assert timestamp.compare(actual, upper) != order.Gt
}

pub fn upload_retention_defaults_and_zero_omit_expiration_test() {
  use #(default_body, default_output) <- promise.await(
    run_upload_for_retention(None, fn(request) { request }),
  )
  assert None == expiration_from_body(default_body)
  assert "" == default_output

  use #(zero_body, zero_output) <- promise.await(
    run_upload_for_retention(None, fn(request) {
      artifact.upload_retention_days(request, 0)
    }),
  )
  assert None == expiration_from_body(zero_body)
  assert "" == zero_output
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn upload_retention_negative_is_ignored_test() {
  use #(body, output) <- promise.await(
    run_upload_for_retention(None, fn(request) {
      artifact.upload_retention_days(request, -1)
    }),
  )
  assert None == expiration_from_body(body)
  assert "::warning::upload_retention_requested cannot be negative, got -1\n"
    == output
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn upload_retention_caps_at_repository_maximum_test() {
  use #(body, output) <- promise.await(
    run_upload_for_retention(Some("90"), fn(request) {
      artifact.upload_retention_days(request, 120)
    }),
  )
  assert_expiration_days(body, 90)
  assert "::warning::upload_retention_days 120 is greater than the repository maximum retention 90\n"
    == output
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn upload_retention_uses_requested_values_test() {
  use #(capped_body, capped_output) <- promise.await(
    run_upload_for_retention(Some("90"), fn(request) {
      artifact.upload_retention_days(request, 30)
    }),
  )
  assert "" == capped_output
  assert_expiration_days(capped_body, 30)

  use #(uncapped_body, uncapped_output) <- promise.await(
    run_upload_for_retention(None, fn(request) {
      artifact.upload_retention_days(request, 30)
    }),
  )
  assert "" == uncapped_output
  assert_expiration_days(uncapped_body, 30)

  use #(invalid_body, invalid_output) <- promise.await(
    run_upload_for_retention(Some("invalid"), fn(request) {
      artifact.upload_retention_days(request, 30)
    }),
  )
  assert "" == invalid_output
  assert_expiration_days(invalid_body, 30)
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

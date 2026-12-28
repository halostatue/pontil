import envoy
import gleam/bit_array
import gleam/crypto
import gleam/fetch
import gleam/http/response
import gleam/int
import gleam/javascript/promise
import gleam/option.{type Option, None, Some}
import gleam/string
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/error
import pontil/artifact/internal/download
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
  envoy.set("GITHUB_WORKSPACE", "test/_temp/download")
  let assert Ok(Nil) = test_support.reset_temp_directory()
  Nil
}

fn fast_config(sender: client.RawSend) -> client.Client {
  let base = client.new()
  base
  |> client.raw_send(with: sender)
  |> client.retry(
    with: client.Retry(..base.retry, sleep: fn(_) { promise.resolve(Nil) }),
  )
}

fn versioned_probe(body: String, etag: String) -> fetch.FetchResponse {
  let size = string.length(body)
  test_support.response(
    status: 206,
    headers: [
      #(
        "content-range",
        "bytes 0-" <> int.to_string(size - 1) <> "/" <> int.to_string(size),
      ),
      #("content-type", "text/plain"),
      #("etag", etag),
    ],
    body:,
  )
}

fn assert_digest_mismatch(
  config: client.Client,
  request: artifact.DownloadRequest,
  expected: Bool,
) -> promise.Promise(Nil) {
  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  let assert Ok(response) = result
  assert expected == response.digest_mismatch
  promise.resolve(Nil)
}

fn sender() {
  fn(request) {
    assert client.new().user_agent
      == test_support.request_header(request, "user-agent")
    use body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" -> {
        assert string.contains(body, "\"id_filter\":\"42\"")
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"42\",\"name\":\"artifact\",\"size\":\"7\"}]}",
        )
      }
      "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"signed_url\":\"https://blob.example/raw?sig=download-test-signature\"}",
        )
      "/raw" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.range_response(
              bit_array.from_string("content"),
              "bytes=-65633",
              "text/plain",
            )
          _ ->
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename*=UTF-8''raw.txt"),
              ],
              body: "content",
            )
        }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    Ok(response)
  }
}

fn sha256_digest(value: String) -> String {
  value
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn digest_sender(artifact_digest: Option(String)) -> client.RawSend {
  fn(request) {
    assert client.new().user_agent
      == test_support.request_header(request, "user-agent")
    use body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" -> {
        assert string.contains(body, "\"id_filter\":\"42\"")
        let digest_field = case artifact_digest {
          Some(digest) -> ",\"digest\":\"" <> digest <> "\""
          None -> ""
        }
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"42\",\"name\":\"artifact\",\"size\":\"7\""
            <> digest_field
            <> "}]}",
        )
      }
      "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"signed_url\":\"https://blob.example/raw?sig=download-test-signature\"}",
        )
      "/raw" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.range_response(
              bit_array.from_string("content"),
              "bytes=-65633",
              "text/plain",
            )
          _ ->
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename*=UTF-8''raw.txt"),
              ],
              body: "content",
            )
        }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    Ok(response)
  }
}

pub fn download_defaults_to_normalized_listed_digest_test() {
  prepare_environment()
  let content_digest = sha256_digest("content")
  let config =
    client.new()
    |> client.raw_send(
      with: digest_sender(Some(string.uppercase(content_digest))),
    )
  let request =
    artifact.download_request(42)
    |> artifact.download_extract_archive(False)

  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: Some("sha256:" <> content_digest),
      actual_digest: "sha256:" <> content_digest,
    ))
    == result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn explicit_expected_hash_overrides_listed_digest_test() {
  prepare_environment()
  let content_digest = sha256_digest("content")
  let config =
    client.new()
    |> client.raw_send(
      with: digest_sender(Some("sha256:" <> string.repeat("0", 64))),
    )
  let request =
    artifact.download_request(42)
    |> artifact.download_expected_hash(content_digest)
    |> artifact.download_extract_archive(False)

  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: Some("sha256:" <> content_digest),
      actual_digest: "sha256:" <> content_digest,
    ))
    == result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn missing_listed_digest_skips_digest_check_test() {
  prepare_environment()
  let content_digest = sha256_digest("content")
  let config =
    client.new()
    |> client.raw_send(with: digest_sender(None))
  let request =
    artifact.download_request(42)
    |> artifact.download_extract_archive(False)

  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: None,
      actual_digest: "sha256:" <> content_digest,
    ))
    == result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn invalid_listed_digest_skips_digest_check_test() {
  prepare_environment()
  let content_digest = sha256_digest("content")
  let config =
    client.new()
    |> client.raw_send(with: digest_sender(Some("")))
  let request =
    artifact.download_request(42)
    |> artifact.download_extract_archive(False)

  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: None,
      actual_digest: "sha256:" <> content_digest,
    ))
    == result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn zip_extraction_errors_are_not_resumable_test() {
  assert !download.is_resumable(
    error.Archive(error.InvalidZipArchive(error.EntryRangesInvalid)),
  )
  assert download.is_resumable(error.Transfer(error.DownloadStalled))
}

pub fn ranged_download_requires_etag_test() {
  assert Error(error.Transfer(error.MissingBlobEtag))
    == download.require_etag(None)
  assert Ok("\"etag\"") == download.require_etag(Some("\"etag\""))
}

pub fn range_response_rejects_invalid_content_range_test() {
  let missing = response.Response(status: 206, headers: [], body: <<1, 2>>)
  let assert Error(error.Transfer(error.InvalidContentRange(_))) =
    download.validate_range_response(missing)

  let mismatched =
    response.Response(
      status: 206,
      headers: [#("content-range", "bytes 0-9/10")],
      body: <<1, 2>>,
    )
  let assert Error(error.Transfer(error.InvalidContentRange(_))) =
    download.validate_range_response(mismatched)
}

pub fn body_chunk_timeout_uses_injected_timer_test() {
  let response =
    test_support.stalled_response()
    |> fetch.from_fetch_response
  let assert Ok(reader) = fetch.stream_body(response)
  let timer = fn(_) { #(promise.resolve(Nil), fn() { Nil }) }
  use event <- promise.await(download.read_chunk_with_timer(reader, 1, timer))
  assert download.ChunkTimeout == event
  promise.resolve(Nil)
}

pub fn resumes_streaming_zip_extraction_test() {
  prepare_environment()
  let contents = string.repeat("abcdefghijklmnopqrstuvwxyz0123456789", 1000)
  let bytes = test_support.zip_one("large.txt", contents, True, False)
  let counter = test_support.new_counter()
  let send = fn(request) {
    use _body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"42\",\"name\":\"artifact\",\"size\":\"36000\"}]}",
        )
      "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"signed_url\":\"https://blob.example/resume.zip?sig=zip-resume\"}",
        )
      "/resume.zip" -> {
        let range = test_support.request_header(request, "range")
        let is_stream = string.ends_with(range, "-") && range != "bytes=-65633"
        case is_stream {
          True ->
            case test_support.next(counter) {
              0 ->
                test_support.failing_range_response(
                  bytes,
                  range,
                  "application/zip",
                  50,
                )
              _ -> test_support.range_response(bytes, range, "application/zip")
            }
          False -> test_support.range_response(bytes, range, "application/zip")
        }
      }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    Ok(response)
  }
  let base = client.new()
  let config =
    base
    |> client.raw_send(with: send)
    |> client.retry(
      with: client.Retry(..base.retry, sleep: fn(_) { promise.resolve(Nil) }),
    )
  use #(result, _output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(artifact.download_request(42), config)
    }),
  )
  let assert Ok(_) = result
  assert Ok(contents) == simplifile.read("test/_temp/download/large.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn streams_zip_without_temporary_archive_test() {
  prepare_environment()
  let bytes = test_support.zip_one("nested/file.txt", "zipped", True, False)
  let send = fn(request) {
    use _body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"42\",\"name\":\"artifact\",\"size\":\"6\"}]}",
        )
      "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"signed_url\":\"https://blob.example/archive.zip?sig=zip-signature\"}",
        )
      "/archive.zip" -> {
        let range = test_support.request_header(request, "range")
        case range == "bytes=-65633" {
          True -> Nil
          False -> {
            assert "\"fixture-etag\""
              == test_support.request_header(request, "if-match")
          }
        }
        test_support.range_response(bytes, range, "application/zip")
      }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    Ok(response)
  }
  let config = client.new() |> client.raw_send(with: send)
  use #(result, _output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(artifact.download_request(42), config)
    }),
  )
  let assert Ok(_) = result
  assert Ok("zipped") == simplifile.read("test/_temp/download/nested/file.txt")
  assert Ok(False)
    == simplifile.exists(
      "test/_temp/download/.pontil-artifact-download.part",
      False,
    )
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn resumes_partial_download_with_range_test() {
  prepare_environment()
  let counter = test_support.new_counter()
  let send = fn(request) {
    use body <- promise.map(test_support.request_body(request))
    let response = case test_support.request_path(request) {
      "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"42\",\"name\":\"artifact\",\"size\":\"7\"}]}",
        )
      "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"signed_url\":\"https://blob.example/raw?sig=resume-signature\"}",
        )
      "/raw" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.response(
              status: 206,
              headers: [
                #("content-range", "bytes 0-6/7"),
                #("content-type", "text/plain"),
                #("etag", "\"raw-etag\""),
              ],
              body: "content",
            )
          _ -> {
            assert "\"raw-etag\""
              == test_support.request_header(request, "if-match")
            case test_support.next(counter) {
              0 ->
                test_support.failing_response(
                  status: 200,
                  headers: [
                    #("content-disposition", "attachment; filename=resume.txt"),
                  ],
                  body: "con",
                )
              _ -> {
                assert "bytes=3-"
                  == test_support.request_header(request, "range")
                test_support.response(
                  status: 206,
                  headers: [
                    #("content-disposition", "attachment; filename=resume.txt"),
                    #("content-range", "bytes 3-6/7"),
                    #("etag", "\"raw-etag\""),
                  ],
                  body: "tent",
                )
              }
            }
          }
        }
      _ -> {
        let _ = body
        test_support.response(status: 500, headers: [], body: "unexpected")
      }
    }
    Ok(response)
  }
  let base = client.new()
  let config =
    base
    |> client.raw_send(with: send)
    |> client.retry(
      with: client.Retry(..base.retry, sleep: fn(_) { promise.resolve(Nil) }),
    )
  let request =
    artifact.download_request(42) |> artifact.download_extract_archive(False)
  use #(_result, _output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok("content") == simplifile.read("test/_temp/download/resume.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn downloads_raw_content_and_reports_digest_mismatch_test() {
  prepare_environment()
  let digest =
    "content"
    |> bit_array.from_string
    |> crypto.hash(crypto.Sha256, _)
    |> bit_array.base16_encode
    |> string.lowercase
  let config = client.new() |> client.raw_send(with: sender())
  let request =
    artifact.download_request(42)
    |> artifact.download_expected_hash(digest)
    |> artifact.download_extract_archive(False)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: Some("sha256:" <> digest),
      actual_digest: "sha256:" <> digest,
    ))
    == result
  assert string.contains(output, "Workflow Run Backend ID")
  assert Ok("content") == simplifile.read("test/_temp/download/raw.txt")

  let mismatch =
    artifact.download_expected_hash(request, string.repeat("0", 64))
  use #(mismatch_result, mismatch_output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(mismatch, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: True,
      expected_digest: Some("sha256:" <> string.repeat("0", 64)),
      actual_digest: "sha256:" <> digest,
    ))
    == mismatch_result
  assert string.contains(mismatch_output, "Workflow Job Run Backend ID")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

fn disposition_sender(disposition: String) -> client.RawSend {
  let inner = sender()
  fn(request) {
    case
      test_support.request_path(request),
      test_support.request_header(request, "range")
    {
      "/raw", range if range != "bytes=-65633" ->
        promise.resolve(
          Ok(test_support.response(
            status: 200,
            headers: [#("content-disposition", disposition)],
            body: "content",
          )),
        )
      _, _ -> inner(request)
    }
  }
}

fn assert_unsafe_disposition_falls_back(
  disposition: String,
) -> promise.Promise(Nil) {
  prepare_environment()
  let config =
    client.new() |> client.raw_send(with: disposition_sender(disposition))
  let request =
    artifact.download_request(42)
    |> artifact.download_extract_archive(False)

  use #(result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(request, config)
    }),
  )
  let assert Ok(_) = result
  assert Ok("content") == simplifile.read("test/_temp/download/raw")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn disposition_filename_dot_dot_falls_back_to_url_name_test() {
  assert_unsafe_disposition_falls_back("attachment; filename=\"..\"")
}

pub fn disposition_filename_dot_falls_back_to_url_name_test() {
  assert_unsafe_disposition_falls_back("attachment; filename=.")
}

pub fn disposition_filename_trailing_dot_dot_falls_back_to_url_name_test() {
  assert_unsafe_disposition_falls_back("attachment; filename*=UTF-8''dir%2F..")
}

pub fn download_expected_hash_empty_and_invalid_values_test() {
  prepare_environment()
  let digest =
    "content"
    |> bit_array.from_string
    |> crypto.hash(crypto.Sha256, _)
    |> bit_array.base16_encode
    |> string.lowercase
  let config = client.new() |> client.raw_send(with: sender())
  let base =
    artifact.download_request(42)
    |> artifact.download_extract_archive(False)
  let #(request, valid_output) =
    take.with_stdout(fn() {
      artifact.download_expected_hash(base, string.repeat("0", 64))
    })
  assert "" == valid_output

  let #(normalized, normalized_output) =
    take.with_stdout(fn() {
      artifact.download_expected_hash(base, string.uppercase(digest))
    })
  assert "" == normalized_output
  use _ <- promise.await(assert_digest_mismatch(config, normalized, False))

  let #(prefixed, prefixed_output) =
    take.with_stdout(fn() {
      artifact.download_expected_hash(base, "sha256:" <> digest)
    })
  assert "" == prefixed_output
  use _ <- promise.await(assert_digest_mismatch(config, prefixed, False))

  let #(double_prefixed, double_prefixed_output) =
    take.with_stdout(fn() {
      artifact.download_expected_hash(base, "sha256:sha256:" <> digest)
    })
  assert "::warning::download_expected_hash must be a valid SHA256 hash string (64 hex characters)\n"
    == double_prefixed_output
  use _ <- promise.await(assert_digest_mismatch(config, double_prefixed, False))

  let #(cleared, clear_output) =
    take.with_stdout(fn() { artifact.download_expected_hash(request, "") })
  assert "" == clear_output
  use #(cleared_result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(cleared, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: False,
      expected_digest: None,
      actual_digest: "sha256:" <> digest,
    ))
    == cleared_result

  let #(ignored, invalid_output) =
    take.with_stdout(fn() {
      artifact.download_expected_hash(request, "sha256:nope")
    })
  assert "::warning::download_expected_hash must be a valid SHA256 hash string (64 hex characters)\n"
    == invalid_output
  use #(ignored_result, _) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_download(ignored, config)
    }),
  )
  assert Ok(types.DownloadArtifactResponse(
      download_path: "test/_temp/download",
      digest_mismatch: True,
      expected_digest: Some("sha256:" <> string.repeat("0", 64)),
      actual_digest: "sha256:" <> digest,
    ))
    == ignored_result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn partial_downloads_are_keyed_by_identity_and_etag_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/download")
  let send = fn(request) {
    let response = case test_support.request_path(request) {
      "/a" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" -> versioned_probe("old", "\"v1\"")
          _ ->
            test_support.failing_response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename=a.txt"),
              ],
              body: "old",
            )
        }
      "/b" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" -> versioned_probe("new", "\"v1\"")
          range -> {
            assert "" == range
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename=b.txt"),
              ],
              body: "new",
            )
          }
        }
      "/c" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" -> versioned_probe("fresh", "\"v2\"")
          range -> {
            assert "" == range
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename=c.txt"),
              ],
              body: "fresh",
            )
          }
        }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    promise.resolve(Ok(response))
  }
  let config = fast_config(send)
  let directory = Some("test/_temp/download")

  use #(first, first_output) <- promise.await(
    take_promise.with_stdout(fn() {
      download.from_url_for(
        config,
        "https://blob.example/a",
        directory,
        True,
        "artifact-a",
      )
    }),
  )
  let assert Error(error.DownloadFailed(5, _)) = first
  assert string.contains(first_output, "Download attempt failed")

  use #(second, _) <- promise.await(
    take_promise.with_stdout(fn() {
      download.from_url_for(
        config,
        "https://blob.example/b",
        directory,
        True,
        "artifact-b",
      )
    }),
  )
  let assert Ok(_) = second
  assert Ok("new") == simplifile.read("test/_temp/download/b.txt")
  assert Ok(False) == simplifile.is_file("test/_temp/download/a.txt")

  use #(third, _) <- promise.await(
    take_promise.with_stdout(fn() {
      download.from_url_for(
        config,
        "https://blob.example/c",
        directory,
        True,
        "artifact-a",
      )
    }),
  )
  let assert Ok(_) = third
  assert Ok("fresh") == simplifile.read("test/_temp/download/c.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn raw_resume_requires_etag_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/download")
  let counter = test_support.new_counter()
  let send = fn(request) {
    let response = case test_support.request_path(request) {
      "/raw-no-etag" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.range_response_without_etag(
              bit_array.from_string("old"),
              "bytes=-65633",
              "text/plain",
            )
          range -> {
            assert "" == range
            case test_support.next(counter) < 5 {
              True ->
                test_support.failing_response(
                  status: 200,
                  headers: [
                    #("content-disposition", "attachment; filename=raw.txt"),
                  ],
                  body: "old",
                )
              False ->
                test_support.response(
                  status: 200,
                  headers: [
                    #("content-disposition", "attachment; filename=raw.txt"),
                  ],
                  body: "new",
                )
            }
          }
        }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    promise.resolve(Ok(response))
  }
  let config = fast_config(send)
  let directory = Some("test/_temp/download")
  let url = "https://blob.example/raw-no-etag"

  use #(first, first_output) <- promise.await(
    take_promise.with_stdout(fn() {
      download.from_url(config, url, directory, True)
    }),
  )
  let assert Error(error.DownloadFailed(5, _)) = first
  assert string.contains(first_output, "Download attempt failed")

  use #(second, _) <- promise.await(
    take_promise.with_stdout(fn() {
      download.from_url(config, url, directory, True)
    }),
  )
  let assert Ok(_) = second
  assert Ok("new") == simplifile.read("test/_temp/download/raw.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn concurrent_raw_downloads_use_distinct_partial_files_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/download")
  let send = fn(request) {
    let range = test_support.request_header(request, "range")
    case test_support.request_path(request) {
      "/a" ->
        case range {
          "bytes=-65633" ->
            promise.resolve(
              Ok(test_support.range_response(
                bit_array.from_string("AAAA"),
                range,
                "text/plain",
              )),
            )
          _ ->
            promise.map(promise.wait(5), fn(_) {
              Ok(test_support.response(
                status: 200,
                headers: [
                  #("content-disposition", "attachment; filename=a.txt"),
                ],
                body: "AAAA",
              ))
            })
        }
      "/b" ->
        case range {
          "bytes=-65633" ->
            promise.resolve(
              Ok(test_support.range_response(
                bit_array.from_string("BBBB"),
                range,
                "text/plain",
              )),
            )
          _ ->
            promise.resolve(
              Ok(test_support.response(
                status: 200,
                headers: [
                  #("content-disposition", "attachment; filename=b.txt"),
                ],
                body: "BBBB",
              )),
            )
        }
      _ ->
        promise.resolve(
          Ok(test_support.response(status: 500, headers: [], body: "unexpected")),
        )
    }
  }
  let config = fast_config(send)
  let directory = Some("test/_temp/download")

  use results <- promise.await(
    promise.await_list([
      download.from_url_for(
        config,
        "https://blob.example/a",
        directory,
        True,
        "shared",
      ),
      download.from_url_for(
        config,
        "https://blob.example/b",
        directory,
        True,
        "shared",
      ),
    ]),
  )
  let assert [Ok(_), Ok(_)] = results
  assert Ok("AAAA") == simplifile.read("test/_temp/download/a.txt")
  assert Ok("BBBB") == simplifile.read("test/_temp/download/b.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn raw_download_does_not_retry_local_file_errors_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) =
    simplifile.create_directory_all("test/_temp/download/raw.txt")
  let assert Ok(Nil) =
    simplifile.write("test/_temp/download/raw.txt/child", "occupied")
  let raw_requests = test_support.new_counter()
  let send = fn(request) {
    let response = case test_support.request_path(request) {
      "/raw" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.range_response(
              bit_array.from_string("content"),
              "bytes=-65633",
              "text/plain",
            )
          _ -> {
            let _ = test_support.next(raw_requests)
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename=raw.txt"),
              ],
              body: "content",
            )
          }
        }
      _ -> test_support.response(status: 500, headers: [], body: "unexpected")
    }
    promise.resolve(Ok(response))
  }

  use result <- promise.await(download.from_url(
    fast_config(send),
    "https://blob.example/raw",
    Some("test/_temp/download"),
    True,
  ))
  let assert Error(error.Transfer(error.FileError(_, _))) = result
  assert 1 == test_support.next(raw_requests)
  assert Ok(True) == simplifile.is_directory("test/_temp/download/raw.txt")
  assert Ok(True) == simplifile.is_file("test/_temp/download/raw.txt/child")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

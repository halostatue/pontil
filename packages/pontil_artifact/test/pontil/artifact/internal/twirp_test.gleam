import gleam/fetch
import gleam/http
import gleam/int
import gleam/io
import gleam/javascript/promise
import gleam/option.{None, Some}
import gleam/string
import pontil
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/error as artifact_error
import pontil/artifact/internal/twirp
import pontil/artifact/test_support
import pontil/artifact/types
import take_promise

fn prepare_environment() {
  test_support.prepare_environment(
    "runtime-token",
    "https://results.example.test/some/path?ignored=yes",
  )
}

fn fake_send(
  status: Int,
  headers: List(#(String, String)),
  body: String,
) -> client.RawSend {
  test_support.sender(status:, headers:, body:)
}

fn logged_fake_send(
  status: Int,
  headers: List(#(String, String)),
  body: String,
) -> client.RawSend {
  let send = fake_send(status, headers, body)
  fn(request) {
    io.println("send")
    send(request)
  }
}

fn fake_sleep(milliseconds: Int) -> promise.Promise(Nil) {
  io.println("sleep " <> int.to_string(milliseconds))
  promise.resolve(Nil)
}

fn test_config(sender: client.RawSend) -> client.Client {
  let base = client.new()
  let retry =
    client.Retry(..base.retry, sleep: fake_sleep, jitter: fn() { 0.0 })
  base
  |> client.raw_send(with: sender)
  |> client.retry(with: retry)
}

fn max_attempts(config: client.Client, count: Int) -> client.Client {
  client.retry(config, with: client.Retry(..config.retry, max_attempts: count))
}

fn jitter(
  config: client.Client,
  with generator: fn() -> Float,
) -> client.Client {
  client.retry(config, with: client.Retry(..config.retry, jitter: generator))
}

fn result_error(result: Result(a, error)) -> error {
  let assert Error(error) = result
  error
}

pub fn create_request_uses_twirp_endpoint_headers_and_json_test() {
  prepare_environment()
  let sender = fn(request) {
    assert "/twirp/github.actions.results.api.v1.ArtifactService/CreateArtifact"
      == test_support.request_path(request)
    assert "Bearer runtime-token"
      == test_support.request_header(request, "authorization")
    assert "application/json"
      == test_support.request_header(request, "content-type")
    assert "test-agent/1.0"
      == test_support.request_header(request, "user-agent")
    use body <- promise.map(test_support.request_body(request))
    assert "{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"name\":\"artifact\",\"version\":7,\"mime_type\":\"application/zip\"}"
      == body
    Ok(test_support.response(
      status: 200,
      headers: [],
      body: "{\"ok\":true,\"signed_upload_url\":\"https://blob.example/file?sig=secret%2Fvalue\",\"unknown\":true}",
    ))
  }
  let request =
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      expires_at: None,
      version: 7,
      mime_type: Some("application/zip"),
    )

  twirp.create_artifact(
    test_config(sender) |> client.user_agent(with: "test-agent/1.0"),
    request,
  )
  |> promise.map(fn(result) {
    assert Ok(twirp.CreateArtifactResponse(
        ok: True,
        signed_upload_url: "https://blob.example/file?sig=secret%2Fvalue",
      ))
      == result
    assert "***" == pontil.mask_secrets("secret/value")
  })
}

pub fn protobuf_json_encoders_omit_defaults_and_stringify_int64_test() {
  let create =
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "",
      name: "artifact",
      expires_at: None,
      version: 0,
      mime_type: None,
    )
  assert "{\"workflow_run_backend_id\":\"run\",\"name\":\"artifact\"}"
    == twirp.encode_create_artifact_request(create)

  let finalize =
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      size: 12_345,
      hash: Some("sha256:digest"),
    )
  assert "{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"name\":\"artifact\",\"size\":\"12345\",\"hash\":\"sha256:digest\"}"
    == twirp.encode_finalize_artifact_request(finalize)

  let list_request =
    twirp.ListArtifactsRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name_filter: Some("artifact"),
      id_filter: Some(42),
    )
  assert "{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"name_filter\":\"artifact\",\"id_filter\":\"42\"}"
    == twirp.encode_list_artifacts_request(list_request)

  let signed_url_request =
    twirp.GetSignedArtifactUrlRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
    )
  assert "{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"name\":\"artifact\"}"
    == twirp.encode_get_signed_artifact_url_request(signed_url_request)

  let delete_request =
    twirp.DeleteArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
    )
  assert "{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"name\":\"artifact\"}"
    == twirp.encode_delete_artifact_request(delete_request)
}

pub fn retries_server_errors_five_times_with_backoff_test() {
  prepare_environment()
  let config = test_config(logged_fake_send(500, [], "{\"msg\":\"boom\"}"))

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.RetryExhausted(
    types.ArtifactService(types.CreateArtifact),
    5,
    artifact_error.UnexpectedStatus(
      types.ArtifactService(types.CreateArtifact),
      http.Post,
      500,
      Some("boom"),
    ),
  ))) = result
  assert "Failed to CreateArtifact: Failed to make request after 5 attempts: Failed request: (500) Internal Server Error: boom"
    == artifact.describe_error(result_error(result))
  assert 5 == test_support.count_line(output, "send")
  assert 1 == test_support.count_line(output, "sleep 8000")
  assert 1 == test_support.count_line(output, "sleep 12000")
  assert 1 == test_support.count_line(output, "sleep 18000")
  assert 1 == test_support.count_line(output, "sleep 27000")
  assert string.contains(
    output,
    "Attempt 1 of 5 failed with error: Failed request: (500) Internal Server Error: boom. Retrying request in 8000 ms...",
  )
  promise.resolve(Nil)
}

pub fn retries_network_errors_test() {
  prepare_environment()
  let sender = fn(_) {
    io.println("send")
    promise.resolve(Error(fetch.NetworkError("ENOTFOUND")))
  }
  let config =
    test_config(sender)
    |> max_attempts(3)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.ListArtifacts, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.RetryExhausted(
    types.ArtifactService(types.ListArtifacts),
    3,
    artifact_error.FetchError(
      types.ArtifactService(types.ListArtifacts),
      http.Post,
      fetch.NetworkError("ENOTFOUND"),
    ),
  ))) = result
  assert 3 == test_support.count_line(output, "send")
  assert 2
    == test_support.count_line(output, "sleep 8000")
    + test_support.count_line(output, "sleep 12000")
  promise.resolve(Nil)
}

pub fn non_retryable_status_fails_without_sleep_test() {
  prepare_environment()
  let config = test_config(logged_fake_send(401, [], "{\"msg\":\"bad token\"}"))

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.DeleteArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.UnexpectedStatus(
    types.ArtifactService(types.DeleteArtifact),
    http.Post,
    401,
    Some("bad token"),
  ))) = result
  assert 1 == test_support.count_line(output, "send")
  assert 0 == test_support.count_line(output, "sleep 8000")
  promise.resolve(Nil)
}

pub fn usage_error_is_not_retried_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(
      500,
      [],
      "{\"msg\":\"insufficient usage remaining\"}",
    ))

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  assert Error(artifact_error.Request(
      artifact_error.ArtifactStorageQuotaExceeded,
    ))
    == result
  assert 1 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn malformed_json_is_retried_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(502, [], "<html>bad gateway</html>"))
    |> max_attempts(2)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.RetryExhausted(
    types.ArtifactService(types.CreateArtifact),
    2,
    artifact_error.UnexpectedStatus(
      types.ArtifactService(types.CreateArtifact),
      http.Post,
      502,
      None,
    ),
  ))) = result
  assert 2 == test_support.count_line(output, "send")
  assert 1 == test_support.count_line(output, "sleep 8000")
  promise.resolve(Nil)
}

pub fn non_json_400_fails_without_retry_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(400, [], "<html>bad request</html>"))
    |> max_attempts(3)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.UnexpectedStatus(
    types.ArtifactService(types.CreateArtifact),
    http.Post,
    400,
    None,
  ))) = result
  assert 1 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn non_json_500_retries_status_error_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(500, [], "<html>failure</html>"))
    |> max_attempts(3)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.RetryExhausted(
    types.ArtifactService(types.CreateArtifact),
    3,
    artifact_error.UnexpectedStatus(
      types.ArtifactService(types.CreateArtifact),
      http.Post,
      500,
      None,
    ),
  ))) = result
  assert 3 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn malformed_success_body_is_not_retried_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(200, [], "<html>not json</html>"))
    |> max_attempts(3)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.JsonError(
    types.ArtifactService(types.CreateArtifact),
    http.Post,
    _,
  ))) = result
  assert 1 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn retry_after_is_read_before_malformed_body_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(429, [#("retry-after", " 30 ")], "not-json"))
    |> max_attempts(2)

  use #(_, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  assert 1 == test_support.count_line(output, "sleep 30000")
  promise.resolve(Nil)
}

pub fn retry_wait_cap_fails_before_excess_sleep_test() {
  prepare_environment()
  let config =
    test_config(logged_fake_send(
      429,
      [#("retry-after", "60")],
      "{\"msg\":\"slow down\"}",
    ))

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(config, types.CreateArtifact, "{}")
    }),
  )
  let assert Error(artifact_error.Request(artifact_error.RetryWaitExceeded(
    types.ArtifactService(types.CreateArtifact),
    60_000,
    120_000,
    artifact_error.UnexpectedStatus(
      types.ArtifactService(types.CreateArtifact),
      http.Post,
      429,
      Some("slow down"),
    ),
  ))) = result
  assert 3 == test_support.count_line(output, "send")
  assert 2 == test_support.count_line(output, "sleep 60000")
  promise.resolve(Nil)
}

pub fn retry_delay_uses_first_fixed_wait_and_jitter_range_test() {
  let base =
    client.new()
    |> jitter(with: fn() { 0.0 })
  assert 8000 == client.delay(base, 0)
  assert 12_000 == client.delay(base, 1)

  let maximum = jitter(base, with: fn() { 0.999999 })
  assert 17_999 == client.delay(maximum, 1)
  assert 8000 == client.delay(base, -1)
}

pub fn method_errors_include_method_name_test() {
  prepare_environment()
  let config =
    test_config(fake_send(500, [], "{\"msg\":\"boom\"}"))
    |> max_attempts(1)
  let request =
    twirp.DeleteArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
    )

  twirp.delete_artifact(config, request)
  |> promise.map(fn(result) {
    let assert Error(artifact_error.Request(artifact_error.RetryExhausted(
      types.ArtifactService(types.DeleteArtifact),
      1,
      artifact_error.UnexpectedStatus(
        types.ArtifactService(types.DeleteArtifact),
        http.Post,
        500,
        Some("boom"),
      ),
    ))) = result
  })
}

pub fn descriptive_conflict_error_includes_backend_message_test() {
  prepare_environment()
  let config =
    test_config(fake_send(
      409,
      [],
      "{\"msg\":\"an artifact with this name already exists on the workflow run\"}",
    ))
  let request =
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      expires_at: None,
      version: 7,
      mime_type: None,
    )

  twirp.create_artifact(config, request)
  |> promise.map(fn(result) {
    let assert Error(artifact_error.Request(artifact_error.UnexpectedStatus(
      types.ArtifactService(types.CreateArtifact),
      http.Post,
      409,
      Some("an artifact with this name already exists on the workflow run"),
    ))) = result
  })
}

pub fn create_and_finalize_reject_not_ok_responses_test() {
  prepare_environment()
  let create_request =
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      expires_at: None,
      version: 7,
      mime_type: None,
    )
  let finalize_request =
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      size: 1,
      hash: None,
    )
  let config = test_config(fake_send(200, [], "{\"ok\":false}"))

  use create <- promise.await(twirp.create_artifact(config, create_request))
  assert Error(
      artifact_error.Request(artifact_error.ArtifactServiceRejected(
        types.CreateArtifact,
      )),
    )
    == create
  use finalize <- promise.await(twirp.finalize_artifact(
    config,
    finalize_request,
  ))
  assert Error(
      artifact_error.Request(artifact_error.ArtifactServiceRejected(
        types.FinalizeArtifact,
      )),
    )
    == finalize
  promise.resolve(Nil)
}

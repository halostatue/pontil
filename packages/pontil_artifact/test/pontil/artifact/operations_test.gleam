import gleam/javascript/promise
import gleam/option
import gleam/string
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/error as artifact_error
import pontil/artifact/test_support
import pontil/artifact/types
import take_promise

fn prepare_environment() {
  test_support.prepare_environment(
    test_support.runtime_token(),
    "https://results.example.test",
  )
}

fn sender(request) {
  use request_body <- promise.map(test_support.request_body(request))
  let body = case test_support.request_path(request) {
    "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" ->
      case string.contains(request_body, "\"name_filter\":\"missing\"") {
        True -> "{\"artifacts\":[]}"
        False ->
          case string.contains(request_body, "\"name_filter\":\"foo\"") {
            True ->
              "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"1\",\"name\":\"foo\",\"size\":\"10\"},{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"3\",\"name\":\"foo\",\"size\":\"30\",\"created_at\":\"2026-01-02T03:04:05Z\",\"digest\":\"sha256:digest\"}]}"
            False ->
              "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"1\",\"name\":\"foo\",\"size\":\"10\"},{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"3\",\"name\":\"foo\",\"size\":\"30\",\"created_at\":\"2026-01-02T03:04:05Z\",\"digest\":\"sha256:digest\"},{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"2\",\"name\":\"bar\",\"size\":\"20\"}]}"
          }
      }
    "/twirp/github.actions.results.api.v1.ArtifactService/DeleteArtifact" -> {
      assert string.contains(request_body, "\"name\":\"foo\"")
      "{\"ok\":true,\"artifact_id\":\"3\"}"
    }
    _ -> "{}"
  }
  Ok(test_support.response(status: 200, headers: [], body:))
}

pub fn lists_latest_artifacts_test() {
  prepare_environment()
  let config = client.new() |> client.raw_send(with: sender)
  let request = artifact.list_request() |> artifact.list_latest(True)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() { artifact.dispatch_list(request, config) }),
  )
  assert Ok(
      types.ListArtifactsResponse(artifacts: [
        types.Artifact(
          created_at: option.Some("2026-01-02T03:04:05Z"),
          digest: option.Some("sha256:digest"),
          id: 3,
          name: "foo",
          size: 30,
        ),
        types.Artifact(
          created_at: option.None,
          digest: option.None,
          id: 2,
          name: "bar",
          size: 20,
        ),
      ]),
    )
    == result
  assert string.contains(output, "Workflow Run Backend ID: run-backend-id")
  assert string.contains(output, "Found 2 artifact(s)")
  promise.resolve(Nil)
}

pub fn gets_newest_artifact_for_name_test() {
  prepare_environment()
  let config = client.new() |> client.raw_send(with: sender)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_get(artifact.get_request("foo"), config)
    }),
  )
  assert Ok(types.Artifact(
      created_at: option.Some("2026-01-02T03:04:05Z"),
      digest: option.Some("sha256:digest"),
      id: 3,
      name: "foo",
      size: 30,
    ))
    == result
  assert string.contains(
    output,
    "More than one artifact found for a single name, returning newest (id: 3)",
  )
  promise.resolve(Nil)
}

pub fn get_and_delete_keep_distinct_not_found_messages_test() {
  prepare_environment()
  let config = client.new() |> client.raw_send(with: sender)

  use #(get_result, get_output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_get(artifact.get_request("missing"), config)
    }),
  )
  let assert Error(get_error) = get_result
  assert Error(artifact_error.ArtifactNotFound(
      artifact_error.ByName("missing"),
      artifact_error.GetArtifact,
    ))
    == get_result
  assert string.contains(
    artifact.describe_error(get_error),
    "Please ensure that your artifact is not expired",
  )
  assert string.contains(get_output, "Workflow Run Backend ID")

  use #(delete_result, delete_output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_delete(artifact.delete_request("missing"), config)
    }),
  )
  assert Error(artifact_error.ArtifactNotFound(
      artifact_error.ByName("missing"),
      artifact_error.DeleteArtifact,
    ))
    == delete_result
  assert string.contains(delete_output, "Workflow Run Backend ID")
  promise.resolve(Nil)
}

pub fn deletes_newest_artifact_for_name_test() {
  prepare_environment()
  let config = client.new() |> client.raw_send(with: sender)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_delete(artifact.delete_request("foo"), config)
    }),
  )
  assert Ok(types.DeleteArtifactResponse(id: 3)) == result
  assert string.contains(output, "Artifact 'foo' (ID: 3) deleted")
  promise.resolve(Nil)
}

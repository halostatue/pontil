import gleam/javascript/promise
import gleam/option.{None, Some}
import pontil/artifact/client
import pontil/artifact/error
import pontil/artifact/internal/twirp
import pontil/artifact/test_support
import pontil/artifact/types

fn prepare_environment() {
  test_support.prepare_environment(
    "runtime-token",
    "https://results.example.test",
  )
}

fn service_send(request) {
  let body = case test_support.request_path(request) {
    "/twirp/github.actions.results.api.v1.ArtifactService/FinalizeArtifact" ->
      "{\"ok\":true,\"artifact_id\":\"123\",\"unknown\":true}"
    "/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts" ->
      "{\"artifacts\":[{\"workflow_run_backend_id\":\"run\",\"workflow_job_run_backend_id\":\"job\",\"database_id\":\"123\",\"name\":\"artifact\",\"size\":\"456\",\"created_at\":\"2026-01-02T03:04:05Z\",\"digest\":\"sha256:digest\",\"unknown\":true}],\"unknown\":true}"
    "/twirp/github.actions.results.api.v1.ArtifactService/GetSignedArtifactURL" ->
      "{\"signed_url\":\"https://blob.example/file?sig=download-secret\",\"unknown\":true}"
    "/twirp/github.actions.results.api.v1.ArtifactService/DeleteArtifact" ->
      "{\"ok\":true,\"artifact_id\":\"123\",\"unknown\":true}"
    _ -> "{}"
  }
  promise.resolve(Ok(test_support.response(status: 200, headers: [], body:)))
}

pub fn decodes_all_twirp_response_shapes_and_ignores_unknown_fields_test() {
  prepare_environment()
  let config = client.new() |> client.raw_send(with: service_send)

  use finalized <- promise.await(twirp.finalize_artifact(
    config,
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      size: 456,
      hash: Some("sha256:digest"),
    ),
  ))
  assert Ok(twirp.FinalizeArtifactResponse(ok: True, artifact_id: 123))
    == finalized

  use listed <- promise.await(twirp.list_artifacts(
    config,
    twirp.ListArtifactsRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name_filter: None,
      id_filter: None,
    ),
  ))
  assert Ok(
      twirp.ListArtifactsResponse(artifacts: [
        twirp.Artifact(
          workflow_run_backend_id: "run",
          workflow_job_run_backend_id: "job",
          database_id: 123,
          name: "artifact",
          size: 456,
          created_at: Some("2026-01-02T03:04:05Z"),
          digest: Some("sha256:digest"),
        ),
      ]),
    )
    == listed

  use signed <- promise.await(twirp.get_signed_artifact_url(
    config,
    twirp.GetSignedArtifactUrlRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
    ),
  ))
  assert Ok(twirp.GetSignedArtifactUrlResponse(
      signed_url: "https://blob.example/file?sig=download-secret",
    ))
    == signed

  use deleted <- promise.await(twirp.delete_artifact(
    config,
    twirp.DeleteArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
    ),
  ))
  assert Ok(twirp.DeleteArtifactResponse(ok: True, artifact_id: 123)) == deleted
  promise.resolve(Nil)
}

pub fn rejects_malformed_int64_fields_test() {
  prepare_environment()
  let send = fn(_) {
    promise.resolve(
      Ok(test_support.response(
        status: 200,
        headers: [],
        body: "{\"ok\":true,\"artifact_id\":\"not-a-number\"}",
      )),
    )
  }
  let config = client.new() |> client.raw_send(with: send)

  use result <- promise.await(twirp.finalize_artifact(
    config,
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      size: 456,
      hash: Some("sha256:digest"),
    ),
  ))
  let assert Error(error.Request(error.ResponseDecodeError(
    types.FinalizeArtifact,
    _,
  ))) = result
  promise.resolve(Nil)
}

pub fn accepts_camel_case_generated_create_response_test() {
  prepare_environment()
  let send = fn(_) {
    promise.resolve(
      Ok(test_support.response(
        status: 200,
        headers: [],
        body: "{\"ok\":true,\"signedUploadUrl\":\"https://blob.example/upload\"}",
      )),
    )
  }
  let config = client.new() |> client.raw_send(with: send)

  twirp.create_artifact(
    config,
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: "run",
      workflow_job_run_backend_id: "job",
      name: "artifact",
      expires_at: None,
      version: 7,
      mime_type: Some("application/zip"),
    ),
  )
  |> promise.map(fn(result) {
    assert Ok(twirp.CreateArtifactResponse(
        ok: True,
        signed_upload_url: "https://blob.example/upload",
      ))
      == result
  })
}

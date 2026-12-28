import envoy
import gleam/int
import gleam/javascript/promise
import gleam/string
import pontil/artifact/client
import pontil/artifact/error
import pontil/artifact/internal/github
import pontil/artifact/test_support
import take_promise

fn selection() -> client.FindBy {
  client.FindBy(
    token: "github-token",
    workflow_run_id: 99,
    repository_owner: "owner",
    repository_name: "repo",
  )
}

fn sender() -> client.RawSend {
  fn(request) {
    assert "Bearer github-token"
      == test_support.request_header(request, "authorization")
    assert "application/vnd.github+json"
      == test_support.request_header(request, "accept")
    assert client.new().user_agent
      == test_support.request_header(request, "user-agent")
    let path = test_support.request_path(request)
    let response = case path, test_support.request_method(request) {
      "/repos/owner/repo/actions/runs/99/artifacts", "GET" ->
        test_support.response(
          status: 200,
          headers: [],
          body: "{\"total_count\":2,\"artifacts\":[{\"id\":1,\"name\":\"artifact\",\"size_in_bytes\":10},{\"id\":2,\"name\":\"artifact\",\"size_in_bytes\":20,\"digest\":\"sha256:digest\"}]}",
        )
      "/repos/owner/repo/actions/artifacts/2", "DELETE" ->
        test_support.response(status: 204, headers: [], body: "")
      "/repos/owner/repo/actions/artifacts/2/zip", "GET" -> {
        assert "manual" == test_support.request_redirect(request)
        test_support.response(
          status: 302,
          headers: [
            #("location", "https://blob.example/archive.zip?sig=secret"),
          ],
          body: "",
        )
      }
      _, _ ->
        test_support.response(status: 500, headers: [], body: "unexpected")
    }
    promise.resolve(Ok(response))
  }
}

pub fn paginates_and_enforces_configured_limit_test() {
  test_support.clean_environment()
  envoy.set("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT", "200")
  let sender = fn(request) {
    let query = test_support.request_query(request)
    let #(id, name) = case string.contains(query, "page=2") {
      True -> #(2, "second")
      False -> #(1, "first")
    }
    let body =
      "{\"total_count\":101,\"artifacts\":[{\"id\":"
      <> int.to_string(id)
      <> ",\"name\":\""
      <> name
      <> "\",\"size_in_bytes\":1}]}"
    promise.resolve(Ok(test_support.response(status: 200, headers: [], body:)))
  }
  let config = client.new() |> client.raw_send(with: sender)
  use #(result, page_output) <- promise.await(
    take_promise.with_stdout(fn() { github.list_artifacts(config, selection()) }),
  )
  let assert Ok([first, second]) = result
  assert 1 == first.id
  assert 2 == second.id
  assert string.contains(page_output, "Fetching page 2")

  envoy.set("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT", "1")
  use #(limited, output) <- promise.await(
    take_promise.with_stdout(fn() { github.list_artifacts(config, selection()) }),
  )
  let assert Ok([only]) = limited
  assert 1 == only.id
  assert string.contains(output, "Results will be incomplete")
  envoy.unset("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT")
  promise.resolve(Nil)
}

pub fn lists_finds_deletes_and_captures_redirect_test() {
  test_support.clean_environment()
  let config = client.new() |> client.raw_send(with: sender())
  use artifacts <- promise.await(github.list_artifacts(config, selection()))
  let assert Ok([first, second]) = artifacts
  assert 1 == first.id
  assert 2 == second.id

  use found <- promise.await(github.find_artifact(
    config,
    selection(),
    "artifact",
    error.GetArtifact,
  ))
  let assert Ok(artifact) = found
  assert 2 == artifact.id

  use deleted <- promise.await(github.delete_artifact(
    config,
    selection(),
    artifact.id,
  ))
  assert Ok(2) == deleted
  use location <- promise.await(github.download_url(
    config,
    selection(),
    artifact.id,
  ))
  assert Ok("https://blob.example/archive.zip?sig=secret") == location
  promise.resolve(Nil)
}

import envoy
import gleam/bit_array
import gleam/crypto
import gleam/javascript/promise
import gleam/option.{Some}
import gleam/string
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/test_support
import pontil/artifact/types
import simplifile
import take_promise

fn selection() -> client.FindBy {
  client.FindBy(
    token: "github-token",
    workflow_run_id: 99,
    repository_owner: "owner",
    repository_name: "repo",
  )
}

fn digest(value: String) -> String {
  value
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn sender() {
  fn(request) {
    let path = test_support.request_path(request)
    let query = test_support.request_query(request)
    let rest_digest = "sha256:" <> digest("rest")
    let response = case path, test_support.request_method(request) {
      "/repos/owner/repo/actions/runs/99/artifacts", "GET" -> {
        assert "Bearer github-token"
          == test_support.request_header(request, "authorization")
        assert client.new().user_agent
          == test_support.request_header(request, "user-agent")
        let body = case string.contains(query, "name=foo") {
          True ->
            "{\"total_count\":2,\"artifacts\":[{\"id\":1,\"name\":\"foo\",\"size_in_bytes\":10},{\"id\":2,\"name\":\"foo\",\"size_in_bytes\":20,\"digest\":\""
            <> rest_digest
            <> "\"}]}"
          False ->
            "{\"total_count\":3,\"artifacts\":[{\"id\":1,\"name\":\"foo\",\"size_in_bytes\":10},{\"id\":2,\"name\":\"foo\",\"size_in_bytes\":20,\"digest\":\""
            <> rest_digest
            <> "\"},{\"id\":3,\"name\":\"bar\",\"size_in_bytes\":30}]}"
        }
        test_support.response(status: 200, headers: [], body:)
      }
      "/repos/owner/repo/actions/artifacts/2", "DELETE" ->
        test_support.response(status: 204, headers: [], body: "")
      "/repos/owner/repo/actions/artifacts/2/zip", "GET" -> {
        assert "manual" == test_support.request_redirect(request)
        test_support.response(
          status: 302,
          headers: [
            #(
              "location",
              "https://blob.example/rest-download?sig=rest-signature",
            ),
          ],
          body: "",
        )
      }
      "/rest-download", "GET" ->
        case test_support.request_header(request, "range") {
          "bytes=-65633" ->
            test_support.range_response(
              bit_array.from_string("rest"),
              "bytes=-65633",
              "text/plain",
            )
          _ ->
            test_support.response(
              status: 200,
              headers: [
                #("content-disposition", "attachment; filename=rest.txt"),
              ],
              body: "rest",
            )
        }
      _, _ -> {
        assert !string.starts_with(path, "/twirp/")
        test_support.response(status: 500, headers: [], body: "unexpected")
      }
    }
    promise.resolve(Ok(response))
  }
}

fn run_operations(config, selection) {
  use listed <- promise.await(
    artifact.list_request()
    |> artifact.list_latest(True)
    |> artifact.list_find_by(selection)
    |> artifact.dispatch_list(config),
  )
  let assert Ok(types.ListArtifactsResponse(artifacts: [bar, newest])) = listed
  assert 2 == newest.id
  assert 3 == bar.id

  use found <- promise.await(
    artifact.get_request("foo")
    |> artifact.get_find_by(selection)
    |> artifact.dispatch_get(config),
  )
  let assert Ok(found) = found
  assert 2 == found.id

  use deleted <- promise.await(
    artifact.delete_request("foo")
    |> artifact.delete_find_by(selection)
    |> artifact.dispatch_delete(config),
  )
  assert Ok(types.DeleteArtifactResponse(id: 2)) == deleted

  let by_id =
    artifact.download_request(2)
    |> artifact.download_extract_archive(False)
    |> artifact.download_find_by(selection)
  use downloaded <- promise.await(artifact.dispatch_download(by_id, config))
  let assert Ok(types.DownloadArtifactResponse(
    digest_mismatch: False,
    expected_digest: Some(expected_by_id),
    actual_digest: actual_by_id,
    ..,
  )) = downloaded
  assert "sha256:" <> digest("rest") == expected_by_id
  assert expected_by_id == actual_by_id
  assert Ok("rest") == simplifile.read("test/_temp/find-by/rest.txt")

  let by_name =
    artifact.download_named_request("foo")
    |> artifact.download_path("test/_temp/find-by-name")
    |> artifact.download_extract_archive(False)
    |> artifact.download_find_by(selection)
  use named <- promise.await(artifact.dispatch_download(by_name, config))
  let assert Ok(types.DownloadArtifactResponse(
    digest_mismatch: False,
    expected_digest: Some(expected_by_name),
    actual_digest: actual_by_name,
    ..,
  )) = named
  assert "sha256:" <> digest("rest") == expected_by_name
  assert expected_by_name == actual_by_name
  assert Ok("rest") == simplifile.read("test/_temp/find-by-name/rest.txt")
  promise.resolve(Nil)
}

pub fn routes_public_operations_through_rest_when_find_by_is_set_test() {
  test_support.clean_environment()
  envoy.set("GITHUB_WORKSPACE", "test/_temp/find-by")
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let config =
    client.new()
    |> client.raw_send(with: sender())

  use #(_, output) <- promise.await(
    take_promise.with_stdout(fn() { run_operations(config, selection()) }),
  )
  assert string.contains(output, "Found 2 artifact(s)")
  assert string.contains(output, "deleted")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

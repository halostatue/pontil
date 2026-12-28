import envoy
import gleam/javascript/promise
import pontil/artifact
import pontil/artifact/client
import pontil/artifact/error as artifact_error
import pontil/artifact/test_support
import pontil/context
import simplifile
import take
import take_promise

fn request_with_archive_disabled(files: List(String)) {
  take.with_stdout(fn() {
    artifact.upload_request("artifact", files, "test/_temp")
    |> artifact.upload_create_archive(False)
  })
}

pub fn upload_create_archive_false_with_multiple_files_warns_and_forces_archive_test() {
  test_support.clean_environment()
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let warning =
    "::warning::upload_create_archive can only be set to `False` if there is one file provided\n"

  let #(empty, empty_output) = request_with_archive_disabled([])
  assert warning == empty_output
  let #(multiple, multiple_output) =
    request_with_archive_disabled(["one", "two"])
  assert warning == multiple_output

  use #(empty_result, empty_output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_upload(empty, client.new())
    }),
  )
  assert "" == empty_output
  assert Error(artifact_error.Transfer(artifact_error.FilesNotFoundError([])))
    == empty_result
  use #(multiple_result, multiple_output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_upload(multiple, client.new())
    }),
  )
  assert "Artifact name is valid!\n" == multiple_output
  let assert Error(artifact_error.Transfer(artifact_error.FileError("one", _))) =
    multiple_result
  promise.resolve(Nil)
}

pub fn raw_upload_rejects_missing_or_invalid_file_test() {
  test_support.clean_environment()
  let assert Ok(Nil) = test_support.reset_temp_directory()
  // Raw uploads resolve files against the root directory. The root must not be
  // ".": resolving it needs Deno read access to the whole package.
  let missing =
    artifact.upload_request("artifact", ["missing.txt"], "test/_temp")
    |> artifact.upload_create_archive(False)
  use missing_result <- promise.await(artifact.dispatch_upload(
    missing,
    client.new(),
  ))
  assert Error(
      artifact_error.Transfer(
        artifact_error.FilesNotFoundError(["missing.txt"]),
      ),
    )
    == missing_result

  let invalid =
    artifact.upload_request("artifact", ["invalid:name"], "test/_temp")
    |> artifact.upload_create_archive(False)
  let assert Ok(Nil) = simplifile.write("test/_temp/invalid:name", "invalid")
  use invalid_result <- promise.await(artifact.dispatch_upload(
    invalid,
    client.new(),
  ))
  let assert Error(artifact_error.Validation(artifact_error.InvalidArtifactName(
    "invalid:name",
  ))) = invalid_result
  promise.resolve(Nil)
}

pub fn empty_artifact_names_are_rejected_before_backend_requests_test() {
  test_support.clean_environment()
  let counter = test_support.new_counter()
  let config =
    client.new()
    |> client.raw_send(with: fn(_) {
      let _ = test_support.next(counter)
      promise.resolve(
        Ok(test_support.response(status: 500, headers: [], body: "unexpected")),
      )
    })

  use get_result <- promise.await(artifact.dispatch_get(
    artifact.get_request(""),
    config,
  ))
  assert Error(
      artifact_error.Validation(artifact_error.InvalidArtifactName("")),
    )
    == get_result

  use delete_result <- promise.await(artifact.dispatch_delete(
    artifact.delete_request(""),
    config,
  ))
  assert Error(
      artifact_error.Validation(artifact_error.InvalidArtifactName("")),
    )
    == delete_result

  let request = artifact.download_named_request("")
  use download_result <- promise.await(artifact.dispatch_download(
    request,
    config,
  ))
  assert Error(
      artifact_error.Validation(artifact_error.InvalidArtifactName("")),
    )
    == download_result
  assert 0 == test_support.next(counter)
  promise.resolve(Nil)
}

pub fn raw_upload_validates_root_directory_test() {
  test_support.clean_environment()
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.write("test/_temp/raw-root.txt", "content")
  let request =
    artifact.upload_request(
      "artifact",
      ["test/_temp/raw-root.txt"],
      "test/_temp/raw-root.txt",
    )
    |> artifact.upload_create_archive(False)

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      artifact.dispatch_upload(request, client.new())
    }),
  )
  assert "" == output
  assert Error(
      artifact_error.Validation(artifact_error.InvalidFilePath(
        "test/_temp/raw-root.txt",
      )),
    )
    == result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn operations_reject_ghes_test() {
  test_support.clean_environment()
  envoy.set("GITHUB_SERVER_URL", "https://enterprise.example.com")
  use result <- promise.await(artifact.dispatch_list(
    artifact.list_request(),
    client.new(),
  ))
  assert Error(artifact_error.UnsupportedServer(context.GHES)) == result
  envoy.unset("GITHUB_SERVER_URL")
  promise.resolve(Nil)
}

pub fn operations_reject_gitea_test() {
  test_support.clean_environment()
  envoy.set("GITEA_ACTIONS", "true")
  envoy.set("GITEA_SERVER_URL", "https://gitea.example.com")
  let request =
    artifact.upload_request("artifact", [], ".")
    |> artifact.upload_create_archive(True)

  use result <- promise.await(artifact.dispatch_upload(request, client.new()))
  assert Error(artifact_error.UnsupportedServer(context.Gitea)) == result
  assert "@actions/artifact v2.0.0+, upload-artifact@v4+ and download-artifact@v4+ are not currently supported on Gitea or Forgejo Actions."
    == artifact.describe_error(artifact_error.UnsupportedServer(context.Gitea))
  envoy.unset("GITEA_ACTIONS")
  envoy.unset("GITEA_SERVER_URL")
  promise.resolve(Nil)
}

pub fn configuration_errors_describe_the_issue_and_name_test() {
  test_support.clean_environment()
  assert "Unable to get the ACTIONS_RUNTIME_TOKEN env variable"
    == artifact.describe_error(
      artifact_error.configuration(artifact_error.MissingEnvironmentVariable(
        "ACTIONS_RUNTIME_TOKEN",
      )),
    )
  assert "Invalid value set for ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS env variable"
    == artifact.describe_error(
      artifact_error.configuration(artifact_error.InvalidEnvironmentVariable(
        "ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS",
      )),
    )
  assert "Invalid value set for ACTIONS_RESULTS_URL env variable"
    == artifact.describe_error(
      artifact_error.configuration(artifact_error.InvalidEnvironmentVariable(
        "ACTIONS_RESULTS_URL",
      )),
    )
}

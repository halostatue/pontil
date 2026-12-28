import gleam/list
import gleam/result
import pontil/artifact
import pontil/artifact/internal/validation
import take

pub fn validates_artifact_names_test() {
  [
    "my\\artifact",
    "my/artifact",
    "my\"artifact",
    "my:artifact",
    "my<artifact",
    "my>artifact",
    "my|artifact",
    "my*artifact",
    "my?artifact",
    "my\rartifact",
    "my\nartifact",
    "",
  ]
  |> list.each(fn(name) {
    assert result.is_error(validation.artifact_name(name))
  })

  ["my-normal-artifact", "myNormalArtifact", "m¥ñðrmålÄr†ï£å¢†"]
  |> list.each(fn(name) {
    let #(result, output) =
      take.with_stdout(fn() { validation.artifact_name(name) })
    assert Ok(Nil) == result
    assert "Artifact name is valid!\n" == output
  })
}

pub fn validation_errors_keep_toolkit_messages_test() {
  let assert Error(name_error) = validation.artifact_name("my/artifact")
  assert "The artifact name is not valid: my/artifact.\n\nInvalid characters include: Double quote \", Colon :, Less than <, Greater than >, Vertical bar |, Asterisk *, Question mark ?, Carriage return \\r, Line feed \\n, Backslash \\, Forward slash /\n\nThese characters are not allowed in the artifact name due to limitations with certain file systems such as NTFS. To maintain file system agnostic behavior, these characters are intentionally not allowed to prevent potential problems with downloads on different file systems."
    == artifact.describe_error(name_error)

  let assert Error(path_error) = validation.file_path("some/bad:path")
  assert "The path for one of the files in artifact is not valid: some/bad:path.\n\nInvalid characters include: Double quote \", Colon :, Less than <, Greater than >, Vertical bar |, Asterisk *, Question mark ?, Carriage return \\r, Line feed \\n\n\nThese characters are not allowed in files that are uploaded due to limitations with certain file systems such as NTFS. To maintain file system agnostic behavior, these characters are intentionally not allowed to prevent potential problems with downloads on different file systems."
    == artifact.describe_error(path_error)

  let assert Error(empty_name) = validation.artifact_name("")
  assert "Provided artifact name input during validation is empty"
    == artifact.describe_error(empty_name)
  let assert Error(empty_path) = validation.file_path("")
  assert "Provided file path input during validation is empty"
    == artifact.describe_error(empty_path)
}

pub fn validates_artifact_file_paths_test() {
  [
    "some/invalid\"artifact/path",
    "some/invalid:artifact/path",
    "some/invalid<artifact/path",
    "some/invalid>artifact/path",
    "some/invalid|artifact/path",
    "some/invalid*artifact/path",
    "some/invalid?artifact/path",
    "some/invalid\rartifact/path",
    "some/invalid\nartifact/path",
    "some/invalid\r\nartifact/path",
    "",
  ]
  |> list.each(fn(path) {
    assert result.is_error(validation.file_path(path))
  })

  [
    "my/perfectly-normal/artifact-path",
    "my/perfectly\\Normal/Artifact-path",
    "m¥/ñðrmål/Är†ï£å¢†",
  ]
  |> list.each(fn(path) {
    assert Ok(Nil) == validation.file_path(path)
  })
}

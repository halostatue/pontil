//// Artifact name and file path validation.

import gleam/bool
import gleam/list
import gleam/string
import pontil
import pontil/artifact/error.{
  type PontilArtifactError, InvalidArtifactName, InvalidFilePath,
}

const invalid_file_path_characters = ["\"", ":", "<", ">", "|", "*", "?"]

const invalid_artifact_name_separators = ["\\", "/"]

/// Validates an artifact name.
pub fn artifact_name(name: String) -> Result(Nil, PontilArtifactError) {
  use <- bool.guard(
    name == "",
    return: Error(error.validation(InvalidArtifactName(name))),
  )
  use <- bool.guard(
    has_invalid_characters(name, invalid_artifact_name_separators),
    return: Error(error.validation(InvalidArtifactName(name))),
  )

  pontil.info("Artifact name is valid!")
  Ok(Nil)
}

/// Validates a file path stored in an artifact.
pub fn file_path(path: String) -> Result(Nil, PontilArtifactError) {
  use <- bool.guard(
    path == "",
    return: Error(error.validation(InvalidFilePath(path))),
  )
  use <- bool.guard(
    has_invalid_characters(path, []),
    return: Error(error.validation(InvalidFilePath(path))),
  )

  Ok(Nil)
}

fn has_invalid_characters(value: String, extra: List(String)) -> Bool {
  list.any(invalid_file_path_characters, string.contains(value, _))
  || invalid_control_character(value)
  || list.any(extra, string.contains(value, _))
}

fn invalid_control_character(value: String) -> Bool {
  value
  |> string.to_utf_codepoints
  |> list.any(fn(value) {
    let value = string.utf_codepoint_to_int(value)
    value == 13 || value == 10
  })
}

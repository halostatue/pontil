//// pontil/context errors. Use `pontil/context.describe_error` for
//// a human-readable description.

import gleam/json
import simplifile

/// Errors returned by pontil/context functions.
///
/// `path` is always a list of keys from the root of the decoded object to the
/// field with the error. List elements are represented by their index as
/// a string (`["commits", "0", "id"]`).
pub type PontilContextError {
  /// The event data file cannot be loaded because `GITHUB_EVENT_PATH` is unset.
  MissingEventPath
  /// A required field is missing from the webhook event data.
  MissingEventField(path: List(String), event_name: String)
  /// A required field is the wrong type in the webhook event data. A JSON
  /// `null` in a non-nullable field is reported here with `found: "Nil"`.
  InvalidEventField(
    path: List(String),
    found: String,
    expected: String,
    event_name: String,
  )
  /// The event data could not be converted to the requested type.
  InvalidEventConversion(expected: String, provided: String)
  /// The webhook event data could not be parsed as JSON.
  EventParseError(json.DecodeError)
  /// The event data file could not be read.
  EventReadError(simplifile.FileError)
  /// A key was not found in a `RawObject`.
  RawObjectKeyMissing(path: List(String))
  /// A key was found in a `RawObject` but the value is not the expected type.
  RawObjectInvalidType(path: List(String), found: String, expected: String)
}

//// Internal mapping of `DecodeError`s to `PontilContextError`.
////
//// Only the first `DecodeError` is reported. An error is treated as a missing
//// field only when it is `expected: "Field", found: "Nothing"` (an absent
//// key); a present JSON `null` in a non-nullable field is an invalid type with
//// `found: "Nil"`.

import gleam/dynamic/decode.{type DecodeError, DecodeError}
import gleam/list
import pontil/context/error.{type PontilContextError}

/// Maps decode errors to `RawObjectKeyMissing` or `RawObjectInvalidType`,
/// prepending `prefix` to the error path.
pub fn to_raw_object_error(
  errors: List(DecodeError),
  prefix: List(String),
) -> PontilContextError {
  case first_error(errors, prefix) {
    Ok(DecodeError(path:, expected:, found:)) ->
      error.RawObjectInvalidType(path:, expected:, found:)
    Error(path) -> error.RawObjectKeyMissing(path:)
  }
}

/// Maps decode errors to `MissingEventField` or `InvalidEventField`,
/// prepending `prefix` to the error path.
pub fn to_event_error(
  errors: List(DecodeError),
  prefix: List(String),
  event_name: String,
) -> PontilContextError {
  case first_error(errors, prefix) {
    Ok(DecodeError(path:, expected:, found:)) ->
      error.InvalidEventField(path:, expected:, found:, event_name:)
    Error(path) -> error.MissingEventField(path:, event_name:)
  }
}

/// Returns `Ok` with the prefixed first error if it is an invalid type, or
/// `Error` with the prefixed path if the field is missing.
///
/// `decode.run` never returns `Error([])`; an empty list is treated as
/// missing at `prefix` so this function is total.
fn first_error(
  errors: List(DecodeError),
  prefix: List(String),
) -> Result(DecodeError, List(String)) {
  case errors {
    [] -> Error(prefix)
    [DecodeError(expected: "Field", found: "Nothing", path:), ..] ->
      Error(list.append(prefix, path))
    [DecodeError(expected:, found:, path:), ..] ->
      Ok(DecodeError(expected:, found:, path: list.append(prefix, path)))
  }
}

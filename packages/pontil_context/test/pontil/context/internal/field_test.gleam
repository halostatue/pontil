import gleam/dynamic
import gleam/dynamic/decode.{DecodeError}
import pontil/context/error
import pontil/context/internal/field

fn missing(path: List(String)) {
  [DecodeError(expected: "Field", found: "Nothing", path:)]
}

fn invalid(path: List(String)) {
  [DecodeError(expected: "Int", found: "String", path:)]
}

pub fn raw_object_empty_is_missing_prefix_test() {
  assert field.to_raw_object_error([], ["a"])
    == error.RawObjectKeyMissing(path: ["a"])
}

pub fn raw_object_missing_test() {
  assert field.to_raw_object_error(missing(["b"]), ["a"])
    == error.RawObjectKeyMissing(path: ["a", "b"])
}

pub fn raw_object_invalid_test() {
  assert field.to_raw_object_error(invalid(["b"]), ["a"])
    == error.RawObjectInvalidType(
      path: ["a", "b"],
      expected: "Int",
      found: "String",
    )
}

pub fn event_empty_is_missing_prefix_test() {
  assert field.to_event_error([], ["a"], "push")
    == error.MissingEventField(path: ["a"], event_name: "push")
}

pub fn event_missing_test() {
  assert field.to_event_error(missing(["b"]), [], "push")
    == error.MissingEventField(path: ["b"], event_name: "push")
}

pub fn event_invalid_test() {
  assert field.to_event_error(invalid(["b"]), [], "push")
    == error.InvalidEventField(
      path: ["b"],
      expected: "Int",
      found: "String",
      event_name: "push",
    )
}

pub fn uses_first_error_test() {
  let errors = [
    DecodeError(expected: "Int", found: "String", path: ["x"]),
    DecodeError(expected: "Field", found: "Nothing", path: ["y"]),
  ]
  assert field.to_raw_object_error(errors, [])
    == error.RawObjectInvalidType(path: ["x"], expected: "Int", found: "String")
}

pub fn null_is_not_missing_test() {
  let assert Error(errors) =
    decode.run(
      dynamic.properties([#(dynamic.string("a"), dynamic.nil())]),
      decode.field("a", decode.string, decode.success),
    )
  assert field.to_raw_object_error(errors, [])
    == error.RawObjectInvalidType(path: ["a"], expected: "String", found: "Nil")
}

pub fn absent_is_missing_test() {
  let assert Error(errors) =
    decode.run(
      dynamic.properties([]),
      decode.field("a", decode.string, decode.success),
    )
  assert field.to_raw_object_error(errors, [])
    == error.RawObjectKeyMissing(path: ["a"])
}

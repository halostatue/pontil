//// Webhook event payload loading, conversion, and raw field access.
////
//// The typed records produced here are defined in `pontil/context/types`.
////
//// ## Loading
////
//// `event` reads and parses the webhook payload as a `RawObject` from the
//// JSON file at `GITHUB_EVENT_PATH`. `load_event` combines `event` with
//// a converter in one step.
////
//// ```gleam
//// let ctx = context.new()
//// use pr <- result.try(payload.load_event(
////   event_name: ctx.event_name,
////   converter: payload.event_to_pull_request,
//// ))
//// let base_sha = pr.pull_request.base.sha
//// ```
////
//// ## Conversion
////
//// The `event_to_*` functions (`event_to_pull_request`, `event_to_issues`,
//// etc.) convert a raw payload to a typed event. Each takes an `event_name`
//// and the raw event data, returning `Error(InvalidEventConversion)` if the
//// event name doesn't match.
////
//// Converted event types (`PullRequestEvent`, `DeleteEvent`, etc.) contain
//// event-level fields (`action`, `sender`, `repository`) and _may_ contain
//// a detail field (`pull_request: PullRequest`) with nested data.
////
//// `raw_to_repository` decodes a rich `Repository` from any event's
//// `repository` field, which contains more information than is provided by
//// `Context.repo`.
////
//// ## Raw field access
////
//// Every event record and its decoded member records includes a `raw` field
//// (`RawObject`) with all original fields, including those not retrieved into
//// the typed record. Data can be retrieved with the `get_*` functions
//// (`get_string`, `get_int`, `get_bool_at`, etc.).

import envoy
import gleam/bool
import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import pontil/context/error.{type PontilContextError}
import pontil/context/internal/decode as decoders
import pontil/context/internal/field
import pontil/context/types.{type RawObject}
import simplifile

/// Load and parse the webhook event data from `GITHUB_EVENT_PATH`.
///
/// Event should be created once and passed to functions that require it.
///
/// Converting the raw event to a typed event as soon as practical is
/// recommended, if the conversion exists.
pub fn event() -> Result(RawObject, PontilContextError) {
  use path <- result.try(
    env_nonempty("GITHUB_EVENT_PATH")
    |> result.replace_error(error.MissingEventPath),
  )

  use contents <- result.try(
    simplifile.read(path)
    |> result.map_error(error.EventReadError),
  )

  json.parse(contents, decoders.raw_decoder())
  |> result.map_error(error.EventParseError)
}

/// Load, parse, and convert the webhook event in one step.
///
/// Reads the event file from `GITHUB_EVENT_PATH` and converts it to the typed
/// event type with the provided converter function.
///
/// ```gleam
/// let ctx = context.new()
/// use pr <- result.try(payload.load_event(
///   event_name: ctx.event_name,
///   converter: payload.event_to_pull_request,
/// ))
///
/// // Equivalent to:
/// use event <- result.try(payload.event())
/// use pr <- result.try(payload.event_to_pull_request(ctx.event_name, event))
/// ```
pub fn load_event(
  event_name event_name: String,
  converter converter: fn(String, RawObject) -> Result(a, PontilContextError),
) -> Result(a, PontilContextError) {
  use event <- result.try(event())
  converter(event_name, event)
}

/// Convert event data to a `PullRequestEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use pr <- result.try(payload.event_to_pull_request(ctx.event_name, event))
/// ```
///
/// Works for both `pull_request` and `pull_request_target` events.
pub fn event_to_pull_request(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.PullRequestEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["pull_request", "pull_request_target"],
    decoder: decoders.pull_request_event_decoder(),
  )
}

/// Convert event data to an `IssuesEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use issue <- result.try(payload.event_to_issues(ctx.event_name, event))
/// ```
pub fn event_to_issues(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.IssuesEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["issues"],
    decoder: decoders.issues_event_decoder(),
  )
}

/// Convert event data to an `IssueCommentEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use comment <- result.try(
///   payload.event_to_issue_comment(ctx.event_name, event),
/// )
/// ```
pub fn event_to_issue_comment(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.IssueCommentEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["issue_comment"],
    decoder: decoders.issue_comment_event_decoder(),
  )
}

/// Convert event data to a `PushEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use push <- result.try(payload.event_to_push(ctx.event_name, event))
/// ```
pub fn event_to_push(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.PushEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["push"],
    decoder: decoders.push_event_decoder(),
  )
}

/// Convert event data to a `ReleaseEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use release <- result.try(payload.event_to_release(ctx.event_name, event))
/// ```
pub fn event_to_release(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.ReleaseEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["release"],
    decoder: decoders.release_event_decoder(),
  )
}

/// Convert event data to a `WorkflowRunEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use run <- result.try(payload.event_to_workflow_run(ctx.event_name, event))
/// ```
pub fn event_to_workflow_run(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.WorkflowRunEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["workflow_run"],
    decoder: decoders.workflow_run_event_decoder(),
  )
}

/// Convert event data to a `DeploymentEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use deployment <- result.try(
///   payload.event_to_deployment(ctx.event_name, event),
/// )
/// ```
pub fn event_to_deployment(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.DeploymentEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["deployment"],
    decoder: decoders.deployment_event_decoder(),
  )
}

/// Convert event data to a `CreateEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use create <- result.try(payload.event_to_create(ctx.event_name, event))
/// ```
pub fn event_to_create(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.CreateEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["create"],
    decoder: decoders.create_event_decoder(),
  )
}

/// Convert event data to a `DeleteEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use delete <- result.try(payload.event_to_delete(ctx.event_name, event))
/// ```
pub fn event_to_delete(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.DeleteEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["delete"],
    decoder: decoders.delete_event_decoder(),
  )
}

/// Convert event data to a `StatusEvent`.
///
/// ```gleam
/// let ctx = context.new()
/// use event <- result.try(payload.event())
/// use status <- result.try(payload.event_to_status(ctx.event_name, event))
/// ```
pub fn event_to_status(
  event_name event_name: String,
  event event_data: RawObject,
) -> Result(types.StatusEvent, PontilContextError) {
  convert(
    event_name:,
    event_data:,
    allowed: ["status"],
    decoder: decoders.status_event_decoder(),
  )
}

/// Convert a `RawObject` into a `Repository` (usually found in an event's
/// `repository` field).
///
/// ```gleam
/// // From raw event data
/// use event <- result.try(payload.event())
/// use repo <- result.try(payload.get_object(event, "repository"))
/// use repo <- result.try(payload.raw_to_repository(repo))
///
/// // From a typed event
/// use pr <- result.try(
///   payload.load_event("pull_request", payload.event_to_pull_request)
/// )
/// use repo <- result.try(payload.raw_to_repository(pr.repository))
/// ```
pub fn raw_to_repository(
  raw: RawObject,
) -> Result(types.Repository, PontilContextError) {
  decode.run(decoders.from_raw(raw), decoders.repository_decoder())
  |> result.map_error(field.to_raw_object_error(_, []))
}

/// Get a string value from a `RawObject` by key.
pub fn get_string(
  raw raw: RawObject,
  key key: String,
) -> Result(String, PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.string)
}

/// Get an `int` value from a `RawObject` by key.
pub fn get_int(
  raw raw: RawObject,
  key key: String,
) -> Result(Int, PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.int)
}

/// Get a `bool` value from a `RawObject` by key.
pub fn get_bool(
  raw raw: RawObject,
  key key: String,
) -> Result(Bool, PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.bool)
}

/// Get a nested object from a `RawObject` by key.
pub fn get_object(
  raw raw: RawObject,
  key key: String,
) -> Result(RawObject, PontilContextError) {
  decode_at(raw:, path: [key], decoder: decoders.raw_decoder())
}

/// Get a `Dynamic` list from a `RawObject` by key.
pub fn get_list(
  raw raw: RawObject,
  key key: String,
) -> Result(List(Dynamic), PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.list(decode.dynamic))
}

/// Get a list of strings from a `RawObject` by key.
pub fn get_string_list(
  raw raw: RawObject,
  key key: String,
) -> Result(List(String), PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.list(decode.string))
}

/// Get a list of objects from a `RawObject` by key.
pub fn get_object_list(
  raw raw: RawObject,
  key key: String,
) -> Result(List(RawObject), PontilContextError) {
  decode_at(raw:, path: [key], decoder: decode.list(decoders.raw_decoder()))
}

/// Get a string value at `path` within a `RawObject`.
pub fn get_string_at(
  raw raw: RawObject,
  path path: List(String),
) -> Result(String, PontilContextError) {
  decode_at(raw:, path:, decoder: decode.string)
}

/// Get an `int` value at `path` within a `RawObject`.
pub fn get_int_at(
  raw raw: RawObject,
  path path: List(String),
) -> Result(Int, PontilContextError) {
  decode_at(raw:, path:, decoder: decode.int)
}

/// Get a `bool` value at `path` within a `RawObject`.
pub fn get_bool_at(
  raw raw: RawObject,
  path path: List(String),
) -> Result(Bool, PontilContextError) {
  decode_at(raw:, path:, decoder: decode.bool)
}

/// Get a nested object at `path` within a `RawObject`.
pub fn get_object_at(
  raw raw: RawObject,
  path path: List(String),
) -> Result(RawObject, PontilContextError) {
  decode_at(raw:, path:, decoder: decoders.raw_decoder())
}

fn convert(
  event_name event_name: String,
  event_data event_data: RawObject,
  allowed allowed: List(String),
  decoder decoder: Decoder(a),
) -> Result(a, PontilContextError) {
  use <- bool.guard(
    !list.contains(allowed, event_name),
    return: Error(error.InvalidEventConversion(
      expected: string.join(allowed, ", "),
      provided: event_name,
    )),
  )

  decode.run(decoders.from_raw(event_data), decoder)
  |> result.map_error(field.to_event_error(_, [], event_name))
}

fn decode_at(
  raw raw: RawObject,
  path path: List(String),
  decoder decoder: Decoder(a),
) -> Result(a, PontilContextError) {
  case path {
    [] -> Error(error.RawObjectKeyMissing(path: []))
    [key, ..rest] -> {
      use value <- result.try(
        dict.get(raw, key)
        |> result.replace_error(error.RawObjectKeyMissing(path: [key])),
      )
      decode.run(value, decode.at(rest, decoder))
      |> result.map_error(field.to_raw_object_error(_, [key]))
    }
  }
}

fn env_nonempty(name: String) -> Result(String, Nil) {
  case envoy.get(name) {
    Ok(value) if value != "" -> Ok(value)
    _ -> Error(Nil)
  }
}

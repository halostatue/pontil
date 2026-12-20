# `pontil_context` Changelog

## 2.0.0 / 2026-12-31

This release rethinks `pontil/context` and contains breaking changes. New
features include more fields on the `Context` record, detection of GHES and
Gitea installations, and functions that return field values without requiring
a full `Context` record.

### Breaking Changes

- `pontil/context/types` defines the webhook event payload types (`RawObject`,
  `Repository`, `PullRequestEvent`, `PullRequest`, `IssueState`, etc.).

- `pontil/context/payload` defines functions related to event payloads. This
  includes `event`, `load_event`, the `event_to_*` conversions,
  `raw_to_repository`, and the raw field accessors (`get_string`, `get_int`,
  `get_bool`, `get_object`, etc.). These functions were moved from
  `pontil/context`.

- `pontil/context/error` defines `PontilContextError`. The defined errors have
  changed, adding `InvalidEventField` and modifying `MissingEventField`,
  `RawObjectKeyMissing`, and `RawObjectInvalidType` to include the `path` to
  the field causing the error.

- Event conversion errors correctly report the event name that was passed to
  the `event_to_*` functions.

- `CreateEvent.ref_type` and `DeleteEvent.ref_type` are no longer strings, but
  are `RefType` instead of `String`. `Context.ref_type` is `Option(RefType)`
  instead of `String`.

- `StatusEvent.state` is now `CommitStatusState` (`StatusPending`,
  `StatusSuccess`, `StatusFailure`, or `StatusError`) instead of `String`. Any
  other value is reported as an `InvalidEventField`.

- `WorkflowRun.status` is now `Option(String)`. The field is required but
  nullable in several workflow run webhook variants, which previously failed
  to decode.

### New Features

- Added `server_type` to `Context` and a `server_type()` function returning a
  `ServerType` (`GitHub`, `GHES`, `Gitea`, or `OtherServer`).

- Added Gitea support. When `GITEA_ACTIONS=true`, `api_url`, `graphql_url`,
  and `server_url` are read from `GITEA_API_URL`, `GITEA_GRAPHQL_URL`, and
  `GITEA_SERVER_URL`. Added `is_gitea()` and `is_ghes()` functions.

- Added functions that read each `Context` field directly from the environment
  (`action()`, `actor()`, `api_url()`, `event_name()`, `sha()`, and so on)
  without building a full `Context`.

- Added `event_is_*` predicates (`event_is_push()`, `event_is_pull_request()`,
  etc.) that read `GITHUB_EVENT_NAME` directly.

- `Context.ref_type` and `ref_type()` return `Option(RefType)`. The value is
  `None` when `GITHUB_REF_TYPE` is unset or empty, and `Some(OtherRef(value))`
  when it is not `branch` or `tag`.

- Added `action_ref`, `action_repository`, `actor_id`, `base_ref`, `head_ref`,
  `ref_protected`, `repository_id`, `repository_owner_id`, `triggering_actor`,
  `workflow_ref`, and `workflow_sha` to `Context`, with matching accessor
  functions. Identifier fields are strings, and `ref_protected` is
  `Option(Bool)`.

## 1.0.0 / 2026-04-29

Initial release of `pontil_context`, adapted from [`@actions/github`][github]
to provide the `github.context` (`context.Context`) and
`github.context.payload` (the output of `context.event()`).

[github]: https://github.com/actions/toolkit/tree/main/core

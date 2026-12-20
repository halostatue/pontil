//// Context for GitHub Actions using pontil.
////
//// This provides the `Context` type built from the GitHub Actions runtime
//// environment, similar to the `context` object provided by `@actions/github`.
//// Webhook payload loading and conversion (similar to `context.payload`) is in
//// `pontil/context/payload`, and the decoded payload types are in
//// `pontil/context/types`.
////
//// ## Basic usage
////
//// ```gleam
//// let ctx = context.new()
//// use pr <- result.try(payload.load_event(
////   event_name: ctx.event_name,
////   converter: payload.event_to_pull_request,
//// ))
//// let base_sha = pr.pull_request.base.sha
//// let head_sha = pr.pull_request.head.sha
//// ```
////
//// ## Context
////
//// The `new` function initializes the context from the GitHub Actions runtime
//// environment. Values missing from or malformed in the runtime environment
//// are set to empty strings (`""`), zero (`0`), or `None` as appropriate. The
//// context repo field may be updated with `set_context_repo_from_event`.
////
//// Most context fields are individually retrievable with functions that match
//// the field names in `Context`.
////
//// ### Event type checking
////
//// The action's event type may be tested in the context with `is_` functions
//// (`is_push`, `is_issues`, `is_pull_request`, etc.), or directly from the
//// environment with `event_is_` functions.
////
//// ## Errors
////
//// All fallible functions in `pontil/context` and `pontil/context/payload`
//// return `pontil/context/error.PontilContextError`. Use `describe_error` for
//// a human-readable description.

import envoy
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import pontil/context/error.{type PontilContextError}
import pontil/context/internal/decode as decoders
import pontil/context/types.{type RawObject, type RefType}
import simplifile

/// Returns a human-readable description of a pontil/context error.
pub fn describe_error(error: PontilContextError) -> String {
  case error {
    error.MissingEventPath ->
      "The event data cannot be loaded because GITHUB_EVENT_PATH is unset"
    error.MissingEventField(path:, event_name:) ->
      "Payload for event "
      <> event_name
      <> " is missing a required field: "
      <> describe_path(path)
    error.InvalidEventField(path:, event_name:, found:, expected:) ->
      "Payload for event "
      <> event_name
      <> " has field "
      <> describe_path(path)
      <> " of type "
      <> found
      <> " which is not "
      <> expected
    error.InvalidEventConversion(expected:, provided:) ->
      "Cannot convert event to " <> expected <> ": event is " <> provided
    error.EventParseError(_) -> "Failed to parse webhook event JSON"
    error.EventReadError(err) ->
      "Failed to read event data: " <> simplifile.describe_error(err)
    error.RawObjectKeyMissing(path:) -> "Key not found: " <> describe_path(path)
    error.RawObjectInvalidType(path:, found:, expected:) ->
      "Value at key "
      <> describe_path(path)
      <> " is "
      <> found
      <> ", not "
      <> expected
  }
}

/// A simplified repository representation parsed from `GITHUB_REPOSITORY`.
pub type Repo {
  Repo(
    /// The full name of the repository (`"halostatue/pontil"`).
    full_name: String,
    /// The name of the repository (`"pontil"`).
    name: String,
    /// The name of the repository owner (`"owner"`).
    owner: String,
  )
}

/// The GitHub Actions execution context, retrieved from environment variables.
///
/// Unless otherwise stated, the default value is `""` for string values and `0`
/// for integer values.
pub type Context {
  Context(
    /// The name of the action read from `GITHUB_ACTION`.
    action: String,
    /// The ref of the action read from `GITHUB_ACTION_REF`.
    action_ref: String,
    /// The repository of the action read from `GITHUB_ACTION_REPOSITORY`.
    action_repository: String,
    /// The name of the actor that triggered this event read from
    /// `GITHUB_ACTOR`.
    actor: String,
    /// The account ID of the actor that triggered the initial workflow run
    /// read from `GITHUB_ACTOR_ID`.
    actor_id: String,
    /// The GitHub API URL read from `GITHUB_API_URL`. The default value is
    /// `"https://api.github.com"`.
    ///
    /// If `GITEA_ACTIONS=true`, this is read from `GITEA_API_URL`.
    api_url: String,
    /// The target branch of the pull request read from `GITHUB_BASE_REF`.
    /// This is empty for events other than `pull_request` and
    /// `pull_request_target`.
    base_ref: String,
    /// The name of the event read from `GITHUB_EVENT_NAME`.
    event_name: String,
    /// The GitHub GraphQL API URL read from `GITHUB_GRAPHQL_URL`. The default
    /// value is `"https://api.github.com/graphql"`.
    ///
    /// If `GITEA_ACTIONS=true`, this is read from `GITEA_GRAPHQL_URL` which is
    /// always `""`.
    graphql_url: String,
    /// The source branch of the pull request read from `GITHUB_HEAD_REF`.
    /// This is empty for events other than `pull_request` and
    /// `pull_request_target`.
    head_ref: String,
    /// The name of the job running the action read from `GITHUB_JOB`.
    job: String,
    /// The ref for this run read from `GITHUB_REF`.
    ///
    /// The value varies based on the trigger (`event_name`):
    ///
    /// - `push`: the branch or tag ref that was pushed.
    /// - `pull_request` (unmerged): the pull request merge branch
    /// - `pull_request` (merged): the branch merged into
    /// - `release`: the release tag created
    ///
    /// For other triggers, this is the branch or tag ref that triggered the
    /// workflow run.
    ///
    /// This is only set if a branch or tag is available for the event type and
    /// is fully formed when provided.
    ///
    /// - Branches produce `refs/heads/<branch_name>`
    /// - Pull requests (except unmerged `pull_request_target`) produce
    ///   `refs/pull/<pr_number>/merge`.
    ///   `pull_request_target` events are marked from the base branch.
    ///   events have the ref
    /// - Tags produce `refs/tags/<tag_name>`.
    ///
    /// For more information about pull request merge branches, see
    /// [Pull requests](https://docs.github.com/en/pull-requests/reference/pull-requests#pull-request-refs-and-merge-branches).
    ref: String,
    /// The short ref name for this run read from `GITHUB_REF_NAME`. A `ref`
    /// value of `refs/heads/feature-branch-1` becomes `feature-branch-1`, and
    /// a pull request is `<pr-number>/merge`.
    ref_name: String,
    /// Whether branch protections or rulesets are configured for the ref
    /// that triggered the workflow run, read from `GITHUB_REF_PROTECTED`.
    /// `None` if the value is unset or is not `true` or `false`.
    ref_protected: Option(Bool),
    /// The type of ref for this run read from `GITHUB_REF_TYPE`. `None` if
    /// unset or empty, and `Some(OtherRef(value))` if not `branch` or `tag`.
    ref_type: Option(RefType),
    /// The repo for this execution context read from `GITHUB_REPOSITORY`.
    ///
    /// This may be replaced with `set_context_repo_from_event`.
    repo: Option(Repo),
    /// The repository ID read from `GITHUB_REPOSITORY_ID`.
    repository_id: String,
    /// The repository owner's account ID read from
    /// `GITHUB_REPOSITORY_OWNER_ID`.
    repository_owner_id: String,
    /// The current run attempt read from `GITHUB_RUN_ATTEMPT`.
    run_attempt: Int,
    /// The current run ID read from `GITHUB_RUN_ID`.
    run_id: Int,
    /// The current run number read from `GITHUB_RUN_NUMBER`.
    run_number: Int,
    /// The type of server running: GitHub (`github.com`), GHES, or Gitea
    /// (`GITEA_ACTIONS=true`).
    server_type: ServerType,
    /// The GitHub server URL read from `GITHUB_SERVER_URL`. The default value
    /// is `"https://github.com"`.
    ///
    /// If `GITEA_ACTIONS=true`, this is read from `GITEA_SERVER_URL`.
    server_url: String,
    /// The SHA for the commit associated with this run (`GITHUB_SHA`).
    sha: String,
    /// The username of the account that initiated the workflow run read
    /// from `GITHUB_TRIGGERING_ACTOR`. This may differ from `actor` when a
    /// workflow run is re-run.
    triggering_actor: String,
    /// The name of the workflow (`GITHUB_WORKFLOW`).
    workflow: String,
    /// The ref path to the workflow read from `GITHUB_WORKFLOW_REF`.
    workflow_ref: String,
    /// The commit SHA for the workflow file read from `GITHUB_WORKFLOW_SHA`.
    workflow_sha: String,
    /// The default working directory on the runner for steps
    /// (`GITHUB_WORKSPACE`).
    workspace: String,
  )
}

/// The type of server that the action is running against.
pub type ServerType {
  GHES
  GitHub
  Gitea
  OtherServer(String)
}

/// Return a `Context` from the runtime environment.
///
/// Context should be created once and passed to functions that require it.
pub fn new() -> Context {
  Context(
    action: action(),
    action_ref: action_ref(),
    action_repository: action_repository(),
    actor: actor(),
    actor_id: actor_id(),
    api_url: api_url(),
    base_ref: base_ref(),
    event_name: event_name(),
    graphql_url: graphql_url(),
    head_ref: head_ref(),
    job: job(),
    ref: ref(),
    ref_name: ref_name(),
    ref_protected: ref_protected(),
    ref_type: ref_type(),
    repo: repo(),
    repository_id: repository_id(),
    repository_owner_id: repository_owner_id(),
    run_attempt: run_attempt(),
    run_id: run_id(),
    run_number: run_number(),
    server_type: server_type(),
    server_url: server_url(),
    sha: sha(),
    triggering_actor: triggering_actor(),
    workflow: workflow(),
    workflow_ref: workflow_ref(),
    workflow_sha: workflow_sha(),
    workspace: workspace(),
  )
}

/// Sets `Context.repo` from the webhook event's `repository` object.
///
/// Returns the context unchanged if the event data does not contain a valid
/// `repository` object.
pub fn set_context_repo_from_event(
  context ctx: Context,
  event event_data: RawObject,
) -> Context {
  case dict.get(event_data, "repository") {
    Ok(repo) -> {
      let decoder = {
        use login <- decode.subfield(["owner", "login"], decode.string)
        use name <- decode.field("name", decode.string)
        decode.success(#(login, name))
      }
      decode.run(repo, decoder)
      |> result.map(fn(pair) {
        let #(owner, name) = pair
        Context(
          ..ctx,
          repo: Some(Repo(owner:, name:, full_name: owner <> "/" <> name)),
        )
      })
      |> result.unwrap(or: ctx)
    }
    Error(Nil) -> ctx
  }
}

/// Returns the name of the action from `GITHUB_ACTION`.
pub fn action() -> String {
  envoy.get("GITHUB_ACTION") |> result.unwrap("")
}

/// Returns the ref of the action from `GITHUB_ACTION_REF`.
pub fn action_ref() -> String {
  envoy.get("GITHUB_ACTION_REF") |> result.unwrap("")
}

/// Returns the repository of the action from `GITHUB_ACTION_REPOSITORY`.
pub fn action_repository() -> String {
  envoy.get("GITHUB_ACTION_REPOSITORY") |> result.unwrap("")
}

/// Returns the name of the actor that triggered this event from `GITHUB_ACTOR`.
pub fn actor() -> String {
  envoy.get("GITHUB_ACTOR") |> result.unwrap("")
}

/// Returns the account ID of the actor that triggered the initial workflow
/// run from `GITHUB_ACTOR_ID`.
pub fn actor_id() -> String {
  envoy.get("GITHUB_ACTOR_ID") |> result.unwrap("")
}

/// Returns the GitHub API URL from `GITHUB_API_URL`. If unset, the default
/// value is `"https://api.github.com"`.
///
/// If `GITEA_ACTIONS=true`, this is read from `GITEA_API_URL`.
pub fn api_url() -> String {
  use <- bool.lazy_guard(is_gitea(), fn() {
    envoy.get("GITEA_API_URL") |> result.unwrap("")
  })

  envoy.get("GITHUB_API_URL") |> result.unwrap("https://api.github.com")
}

/// Returns the target branch of the pull request from `GITHUB_BASE_REF`.
/// This is empty for events other than `pull_request` and
/// `pull_request_target`.
pub fn base_ref() -> String {
  envoy.get("GITHUB_BASE_REF") |> result.unwrap("")
}

/// Returns the event name from `GITHUB_EVENT_NAME`.
pub fn event_name() -> String {
  envoy.get("GITHUB_EVENT_NAME") |> result.unwrap("")
}

/// Returns the GitHub GraphQL API URL from `GITHUB_GRAPHQL_URL`. If unset, the
/// default is `"https://api.github.com/graphql"`.
///
/// If `GITEA_ACTIONS=true`, this is read from `GITEA_GRAPHQL_URL` which is
/// always `""`.
pub fn graphql_url() -> String {
  use <- bool.lazy_guard(is_gitea(), fn() {
    envoy.get("GITEA_GRAPHQL_URL") |> result.unwrap("")
  })

  envoy.get("GITHUB_GRAPHQL_URL")
  |> result.unwrap("https://api.github.com/graphql")
}

/// Returns the source branch of the pull request from `GITHUB_HEAD_REF`.
/// This is empty for events other than `pull_request` and
/// `pull_request_target`.
pub fn head_ref() -> String {
  envoy.get("GITHUB_HEAD_REF") |> result.unwrap("")
}

/// Returns the name of the job running the action from `GITHUB_JOB`.
pub fn job() -> String {
  envoy.get("GITHUB_JOB") |> result.unwrap("")
}

/// Returns the ref (branch, tag, etc.) for this run from `GITHUB_REF`.
pub fn ref() -> String {
  envoy.get("GITHUB_REF") |> result.unwrap("")
}

/// Returns the short ref name for this run from `GITHUB_REF_NAME`.
pub fn ref_name() -> String {
  envoy.get("GITHUB_REF_NAME") |> result.unwrap("")
}

/// Returns whether branch protections or rulesets are configured for the
/// ref that triggered the workflow run, read from `GITHUB_REF_PROTECTED`.
/// Returns `None` if the value is unset or is not `true` or `false`.
pub fn ref_protected() -> Option(Bool) {
  case envoy.get("GITHUB_REF_PROTECTED") {
    Ok("true") -> Some(True)
    Ok("false") -> Some(False)
    _ -> None
  }
}

/// Returns the type of ref for this run from `GITHUB_REF_TYPE`. Returns `None`
/// if unset or empty, and `Some(OtherRef(value))` if not `branch` or `tag`.
pub fn ref_type() -> Option(RefType) {
  case envoy.get("GITHUB_REF_TYPE") {
    Ok(value) if value != "" -> Some(decoders.parse_ref_type(value))
    _ -> None
  }
}

/// Returns the repo for this execution context, derived from
/// `GITHUB_REPOSITORY`.
pub fn repo() -> Option(Repo) {
  case envoy.get("GITHUB_REPOSITORY") {
    Ok(full) ->
      case string.split_once(full, "/") {
        Ok(#(owner, name)) -> Some(Repo(owner:, name:, full_name: full))
        Error(Nil) -> None
      }
    Error(Nil) -> None
  }
}

/// Returns the repository ID from `GITHUB_REPOSITORY_ID`.
pub fn repository_id() -> String {
  envoy.get("GITHUB_REPOSITORY_ID") |> result.unwrap("")
}

/// Returns the repository owner's account ID from
/// `GITHUB_REPOSITORY_OWNER_ID`.
pub fn repository_owner_id() -> String {
  envoy.get("GITHUB_REPOSITORY_OWNER_ID") |> result.unwrap("")
}

/// Returns the current run attempt from `GITHUB_RUN_ATTEMPT`.
pub fn run_attempt() -> Int {
  env_as_int("GITHUB_RUN_ATTEMPT")
}

/// Returns the current run ID from `GITHUB_RUN_ID`.
pub fn run_id() -> Int {
  env_as_int("GITHUB_RUN_ID")
}

/// Returns the current run number from `GITHUB_RUN_NUMBER`.
pub fn run_number() -> Int {
  env_as_int("GITHUB_RUN_NUMBER")
}

/// Returns the type of server running: GitHub (`github.com`), GHES, or Gitea
/// (`GITEA_ACTIONS=true`).
pub fn server_type() -> ServerType {
  use <- bool.guard(is_gitea(), return: Gitea)

  let server_url = server_url()

  let server =
    server_url
    |> uri.parse()
    |> result.unwrap(uri.empty)

  let hostname = server.host |> option.unwrap("") |> string.lowercase

  use <- bool.guard(hostname == "", return: OtherServer(server_url))

  use <- bool.guard(
    hostname != "github.com"
      && !string.ends_with(hostname, ".ghe.com")
      && !string.ends_with(hostname, ".localhost"),
    return: GHES,
  )

  GitHub
}

/// Returns the GitHub server URL from `GITHUB_SERVER_URL`. If unset, the
/// default is `"https://github.com"`.
pub fn server_url() -> String {
  use <- bool.lazy_guard(is_gitea(), fn() {
    envoy.get("GITEA_SERVER_URL") |> result.unwrap("")
  })

  envoy.get("GITHUB_SERVER_URL") |> result.unwrap("https://github.com")
}

/// Returns the SHA for the commit associated with this run from `GITHUB_SHA`.
pub fn sha() -> String {
  envoy.get("GITHUB_SHA") |> result.unwrap("")
}

/// Returns the username of the account that initiated the workflow run
/// from `GITHUB_TRIGGERING_ACTOR`. This may differ from `actor()` when a
/// workflow run is re-run.
pub fn triggering_actor() -> String {
  envoy.get("GITHUB_TRIGGERING_ACTOR") |> result.unwrap("")
}

/// Returns the name of the workflow file from `GITHUB_WORKFLOW`.
pub fn workflow() -> String {
  envoy.get("GITHUB_WORKFLOW") |> result.unwrap("")
}

/// Returns the ref path to the workflow from `GITHUB_WORKFLOW_REF`.
pub fn workflow_ref() -> String {
  envoy.get("GITHUB_WORKFLOW_REF") |> result.unwrap("")
}

/// Returns the commit SHA for the workflow file from `GITHUB_WORKFLOW_SHA`.
pub fn workflow_sha() -> String {
  envoy.get("GITHUB_WORKFLOW_SHA") |> result.unwrap("")
}

/// Returns the default working directory on the runner for steps
/// from `GITHUB_WORKSPACE`.
pub fn workspace() -> String {
  envoy.get("GITHUB_WORKSPACE") |> result.unwrap("")
}

/// Returns `True` if this is a `push` event.
pub fn event_is_push() -> Bool {
  event_name() == "push"
}

/// Returns `True` if this is a `pull_request` event.
pub fn event_is_pull_request() -> Bool {
  event_name() == "pull_request"
}

/// Returns `True` if this is a `pull_request_target` event.
pub fn event_is_pull_request_target() -> Bool {
  event_name() == "pull_request_target"
}

/// Returns `True` if this is an `issues` event.
pub fn event_is_issues() -> Bool {
  event_name() == "issues"
}

/// Returns `True` if this is an `issue_comment` event.
pub fn event_is_issue_comment() -> Bool {
  event_name() == "issue_comment"
}

/// Returns `True` if this is a `workflow_dispatch` event.
pub fn event_is_workflow_dispatch() -> Bool {
  event_name() == "workflow_dispatch"
}

/// Returns `True` if this is a `release` event.
pub fn event_is_release() -> Bool {
  event_name() == "release"
}

/// Returns `True` if this is a `workflow_run` event.
pub fn event_is_workflow_run() -> Bool {
  event_name() == "workflow_run"
}

/// Returns `True` if this is a `deployment` event.
pub fn event_is_deployment() -> Bool {
  event_name() == "deployment"
}

/// Returns `True` if this is a `create` event.
pub fn event_is_create() -> Bool {
  event_name() == "create"
}

/// Returns `True` if this is a `delete` event.
pub fn event_is_delete() -> Bool {
  event_name() == "delete"
}

/// Returns `True` if this is a `status` event.
pub fn event_is_status() -> Bool {
  event_name() == "status"
}

/// Returns `True` if `GITEA_ACTIONS=true`.
pub fn is_gitea() -> Bool {
  envoy.get("GITEA_ACTIONS") == Ok("true")
}

/// Returns `True` if running on GitHub Enterprise Server.
pub fn is_ghes() -> Bool {
  server_type() == GHES
}

/// Returns `True` if this is a `push` event.
pub fn is_push(ctx: Context) -> Bool {
  ctx.event_name == "push"
}

/// Returns `True` if this is a `pull_request` event.
pub fn is_pull_request(ctx: Context) -> Bool {
  ctx.event_name == "pull_request"
}

/// Returns `True` if this is a `pull_request_target` event.
pub fn is_pull_request_target(ctx: Context) -> Bool {
  ctx.event_name == "pull_request_target"
}

/// Returns `True` if this is an `issues` event.
pub fn is_issues(ctx: Context) -> Bool {
  ctx.event_name == "issues"
}

/// Returns `True` if this is an `issue_comment` event.
pub fn is_issue_comment(ctx: Context) -> Bool {
  ctx.event_name == "issue_comment"
}

/// Returns `True` if this is a `workflow_dispatch` event.
pub fn is_workflow_dispatch(ctx: Context) -> Bool {
  ctx.event_name == "workflow_dispatch"
}

/// Returns `True` if this is a `release` event.
pub fn is_release(ctx: Context) -> Bool {
  ctx.event_name == "release"
}

/// Returns `True` if this is a `workflow_run` event.
pub fn is_workflow_run(ctx: Context) -> Bool {
  ctx.event_name == "workflow_run"
}

/// Returns `True` if this is a `deployment` event.
pub fn is_deployment(ctx: Context) -> Bool {
  ctx.event_name == "deployment"
}

/// Returns `True` if this is a `create` event.
pub fn is_create(ctx: Context) -> Bool {
  ctx.event_name == "create"
}

/// Returns `True` if this is a `delete` event.
pub fn is_delete(ctx: Context) -> Bool {
  ctx.event_name == "delete"
}

/// Returns `True` if this is a `status` event.
pub fn is_status(ctx: Context) -> Bool {
  ctx.event_name == "status"
}

fn describe_path(path: List(String)) -> String {
  case path {
    [] -> "(empty path)"
    _ -> string.join(path, ".")
  }
}

fn env_as_int(name: String) -> Int {
  envoy.get(name)
  |> result.try(int.parse)
  |> result.unwrap(0)
}

//// Decoders for webhook event payloads.
////
//// These return raw `DecodeError`s. Mapping is done by the public call
//// interface.
////
//// Event-level decoders are strict: every field must be present, and nullable
//// fields must be present (possibly `null`). Detail decoders follow the
//// OpenAPI description and default optional fields.

import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/option.{None}
import pontil/context/types.{type RawObject}

/// Converts a `RawObject` back to `Dynamic` so it can be run through a decoder.
pub fn from_raw(raw: RawObject) -> Dynamic {
  raw
  |> dict.to_list
  |> list.map(fn(entry) { #(dynamic.string(entry.0), entry.1) })
  |> dynamic.properties
}

/// Decodes a JSON object to a `RawObject`.
pub fn raw_decoder() -> Decoder(RawObject) {
  decode.dict(decode.string, decode.dynamic)
}

/// Decodes `"open"` or `"closed"`.
pub fn issue_state_decoder() -> Decoder(types.IssueState) {
  use value <- decode.then(decode.string)
  case value {
    "open" -> decode.success(types.Open)
    "closed" -> decode.success(types.Closed)
    _ -> decode.failure(types.Open, "IssueState")
  }
}

/// Parses a ref type. `"branch"` and `"tag"` are recognized; any other value
/// is kept as `OtherRef`. Shared with `pontil/context` for `GITHUB_REF_TYPE`.
pub fn parse_ref_type(value: String) -> types.RefType {
  case value {
    "branch" -> types.BranchRef
    "tag" -> types.TagRef
    _ -> types.OtherRef(value)
  }
}

/// Decodes a ref type string. Never fails on a string value.
pub fn ref_type_decoder() -> Decoder(types.RefType) {
  decode.string |> decode.map(parse_ref_type)
}

/// Decodes `"pending"`, `"success"`, `"failure"`, or `"error"`.
pub fn commit_status_state_decoder() -> Decoder(types.CommitStatusState) {
  use value <- decode.then(decode.string)
  case value {
    "pending" -> decode.success(types.StatusPending)
    "success" -> decode.success(types.StatusSuccess)
    "failure" -> decode.success(types.StatusFailure)
    "error" -> decode.success(types.StatusError)
    _ -> decode.failure(types.StatusPending, "CommitStatusState")
  }
}

pub fn github_user_lite_decoder() -> Decoder(types.GitHubUserLite) {
  use raw <- decode.then(raw_decoder())
  use login <- decode.field("login", decode.string)
  decode.success(types.GitHubUserLite(login:, raw:))
}

pub fn git_user_decoder() -> Decoder(types.GitUser) {
  use raw <- decode.then(raw_decoder())
  use name <- decode.optional_field(
    "name",
    None,
    decode.optional(decode.string),
  )
  use email <- decode.optional_field(
    "email",
    None,
    decode.optional(decode.string),
  )
  decode.success(types.GitUser(name:, email:, raw:))
}

pub fn branch_decoder() -> Decoder(types.Branch) {
  use raw <- decode.then(raw_decoder())
  use sha <- decode.field("sha", decode.string)
  use ref <- decode.field("ref", decode.string)
  use label <- decode.optional_field("label", "", decode.string)
  decode.success(types.Branch(sha:, ref:, label:, raw:))
}

pub fn commit_decoder() -> Decoder(types.Commit) {
  use raw <- decode.then(raw_decoder())
  use id <- decode.optional_field("id", "", decode.string)
  use message <- decode.optional_field("message", "", decode.string)
  use timestamp <- decode.optional_field("timestamp", "", decode.string)
  use author <- decode.optional_field(
    "author",
    empty_git_user(),
    git_user_decoder(),
  )
  use committer <- decode.optional_field(
    "committer",
    empty_git_user(),
    git_user_decoder(),
  )
  decode.success(types.Commit(
    id:,
    message:,
    timestamp:,
    author:,
    committer:,
    raw:,
  ))
}

pub fn repository_decoder() -> Decoder(types.Repository) {
  use raw <- decode.then(raw_decoder())
  use id <- decode.field("id", decode.int)
  use name <- decode.field("name", decode.string)
  use full_name <- decode.field("full_name", decode.string)
  use owner <- decode.field("owner", github_user_lite_decoder())
  use private <- decode.field("private", decode.bool)
  use html_url <- decode.field("html_url", decode.string)
  use description <- decode.field("description", decode.optional(decode.string))
  use fork <- decode.field("fork", decode.bool)
  use default_branch <- decode.field("default_branch", decode.string)
  decode.success(types.Repository(
    id:,
    name:,
    full_name:,
    owner:,
    private:,
    html_url:,
    description:,
    fork:,
    default_branch:,
    raw:,
  ))
}

pub fn pull_request_decoder() -> Decoder(types.PullRequest) {
  use raw <- decode.then(raw_decoder())
  use number <- decode.field("number", decode.int)
  use html_url <- decode.field("html_url", decode.string)
  use title <- decode.field("title", decode.string)
  use body <- decode.field("body", decode.optional(decode.string))
  use state <- decode.field("state", issue_state_decoder())
  use merged <- decode.field("merged", decode.optional(decode.bool))
  use draft <- decode.optional_field("draft", False, decode.bool)
  use locked <- decode.field("locked", decode.bool)
  use merge_commit_sha <- decode.field(
    "merge_commit_sha",
    decode.optional(decode.string),
  )
  use base <- decode.field("base", branch_decoder())
  use head <- decode.field("head", branch_decoder())
  use user <- decode.field("user", decode.optional(github_user_lite_decoder()))
  decode.success(types.PullRequest(
    number:,
    html_url:,
    title:,
    body:,
    state:,
    merged:,
    draft:,
    locked:,
    merge_commit_sha:,
    base:,
    head:,
    user:,
    raw:,
  ))
}

pub fn issue_decoder() -> Decoder(types.Issue) {
  use raw <- decode.then(raw_decoder())
  use number <- decode.field("number", decode.int)
  use html_url <- decode.field("html_url", decode.string)
  use title <- decode.field("title", decode.string)
  use body <- decode.field("body", decode.optional(decode.string))
  use state <- decode.optional_field("state", types.Open, issue_state_decoder())
  use locked <- decode.optional_field("locked", False, decode.bool)
  use user <- decode.field("user", decode.optional(github_user_lite_decoder()))
  decode.success(types.Issue(
    number:,
    html_url:,
    title:,
    body:,
    state:,
    locked:,
    user:,
    raw:,
  ))
}

pub fn issue_comment_decoder() -> Decoder(types.IssueComment) {
  use raw <- decode.then(raw_decoder())
  use id <- decode.field("id", decode.int)
  use body <- decode.field("body", decode.string)
  use user <- decode.field("user", decode.optional(github_user_lite_decoder()))
  decode.success(types.IssueComment(id:, body:, user:, raw:))
}

pub fn release_decoder() -> Decoder(types.Release) {
  use raw <- decode.then(raw_decoder())
  use tag_name <- decode.field("tag_name", decode.string)
  use target_commitish <- decode.field("target_commitish", decode.string)
  use name <- decode.field("name", decode.optional(decode.string))
  use draft <- decode.field("draft", decode.bool)
  use prerelease <- decode.field("prerelease", decode.bool)
  use body <- decode.field("body", decode.optional(decode.string))
  use author <- decode.field(
    "author",
    decode.optional(github_user_lite_decoder()),
  )
  decode.success(types.Release(
    tag_name:,
    target_commitish:,
    name:,
    draft:,
    prerelease:,
    body:,
    author:,
    raw:,
  ))
}

pub fn workflow_run_decoder() -> Decoder(types.WorkflowRun) {
  use raw <- decode.then(raw_decoder())
  use id <- decode.field("id", decode.int)
  use name <- decode.field("name", decode.optional(decode.string))
  use head_branch <- decode.field("head_branch", decode.optional(decode.string))
  use head_sha <- decode.field("head_sha", decode.string)
  use status <- decode.field("status", decode.optional(decode.string))
  use conclusion <- decode.field("conclusion", decode.optional(decode.string))
  use event <- decode.field("event", decode.string)
  decode.success(types.WorkflowRun(
    id:,
    name:,
    head_branch:,
    head_sha:,
    status:,
    conclusion:,
    event:,
    raw:,
  ))
}

pub fn deployment_decoder() -> Decoder(types.Deployment) {
  use raw <- decode.then(raw_decoder())
  use id <- decode.field("id", decode.int)
  use ref <- decode.field("ref", decode.string)
  use sha <- decode.field("sha", decode.string)
  use environment <- decode.field("environment", decode.string)
  use description <- decode.field("description", decode.optional(decode.string))
  use creator <- decode.field(
    "creator",
    decode.optional(github_user_lite_decoder()),
  )
  decode.success(types.Deployment(
    id:,
    ref:,
    sha:,
    environment:,
    description:,
    creator:,
    raw:,
  ))
}

pub fn pull_request_event_decoder() -> Decoder(types.PullRequestEvent) {
  use raw <- decode.then(raw_decoder())
  use pull_request <- decode.field("pull_request", pull_request_decoder())
  use action <- decode.field("action", decode.string)
  use number <- decode.field("number", decode.int)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.PullRequestEvent(
    action:,
    number:,
    pull_request:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn issues_event_decoder() -> Decoder(types.IssuesEvent) {
  use raw <- decode.then(raw_decoder())
  use issue <- decode.field("issue", issue_decoder())
  use action <- decode.field("action", decode.string)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.IssuesEvent(action:, issue:, repository:, sender:, raw:))
}

pub fn issue_comment_event_decoder() -> Decoder(types.IssueCommentEvent) {
  use raw <- decode.then(raw_decoder())
  use comment <- decode.field("comment", issue_comment_decoder())
  use issue <- decode.field("issue", issue_decoder())
  use action <- decode.field("action", decode.string)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.IssueCommentEvent(
    action:,
    comment:,
    issue:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn push_event_decoder() -> Decoder(types.PushEvent) {
  use raw <- decode.then(raw_decoder())
  use ref <- decode.field("ref", decode.string)
  use before <- decode.field("before", decode.string)
  use after <- decode.field("after", decode.string)
  use compare <- decode.field("compare", decode.string)
  use created <- decode.field("created", decode.bool)
  use deleted <- decode.field("deleted", decode.bool)
  use forced <- decode.field("forced", decode.bool)
  use base_ref <- decode.field("base_ref", decode.optional(decode.string))
  use commits <- decode.field("commits", decode.list(commit_decoder()))
  use head_commit <- decode.field(
    "head_commit",
    decode.optional(commit_decoder()),
  )
  use pusher <- decode.field("pusher", git_user_decoder())
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.PushEvent(
    ref:,
    before:,
    after:,
    created:,
    deleted:,
    forced:,
    base_ref:,
    compare:,
    commits:,
    head_commit:,
    pusher:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn release_event_decoder() -> Decoder(types.ReleaseEvent) {
  use raw <- decode.then(raw_decoder())
  use release <- decode.field("release", release_decoder())
  use action <- decode.field("action", decode.string)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.ReleaseEvent(
    action:,
    release:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn workflow_run_event_decoder() -> Decoder(types.WorkflowRunEvent) {
  use raw <- decode.then(raw_decoder())
  use workflow_run <- decode.field("workflow_run", workflow_run_decoder())
  use action <- decode.field("action", decode.string)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.WorkflowRunEvent(
    action:,
    workflow_run:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn deployment_event_decoder() -> Decoder(types.DeploymentEvent) {
  use raw <- decode.then(raw_decoder())
  use deployment <- decode.field("deployment", deployment_decoder())
  use action <- decode.field("action", decode.string)
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.DeploymentEvent(
    action:,
    deployment:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn create_event_decoder() -> Decoder(types.CreateEvent) {
  use raw <- decode.then(raw_decoder())
  use ref <- decode.field("ref", decode.string)
  use ref_type <- decode.field("ref_type", ref_type_decoder())
  use master_branch <- decode.field("master_branch", decode.string)
  use description <- decode.field("description", decode.optional(decode.string))
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.CreateEvent(
    ref:,
    ref_type:,
    master_branch:,
    description:,
    repository:,
    sender:,
    raw:,
  ))
}

pub fn delete_event_decoder() -> Decoder(types.DeleteEvent) {
  use raw <- decode.then(raw_decoder())
  use ref <- decode.field("ref", decode.string)
  use ref_type <- decode.field("ref_type", ref_type_decoder())
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.DeleteEvent(ref:, ref_type:, repository:, sender:, raw:))
}

pub fn status_event_decoder() -> Decoder(types.StatusEvent) {
  use raw <- decode.then(raw_decoder())
  use sha <- decode.field("sha", decode.string)
  use state <- decode.field("state", commit_status_state_decoder())
  use context <- decode.field("context", decode.string)
  use description <- decode.field("description", decode.optional(decode.string))
  use target_url <- decode.field("target_url", decode.optional(decode.string))
  use repository <- decode.field("repository", raw_decoder())
  use sender <- decode.field("sender", github_user_lite_decoder())
  decode.success(types.StatusEvent(
    sha:,
    state:,
    context:,
    description:,
    target_url:,
    repository:,
    sender:,
    raw:,
  ))
}

fn empty_git_user() -> types.GitUser {
  types.GitUser(name: None, email: None, raw: dict.new())
}

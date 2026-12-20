//// Webhook event payload types.
////
//// The functions to work with these types are all in `pontil/context/payload`.

import gleam/dict.{type Dict}
import gleam/dynamic.{type Dynamic}
import gleam/option.{type Option}

/// The raw representation of a JSON object from the webhook event data.
///
/// This is a `Dict(String, Dynamic)` containing all fields from the original
/// JSON object or sub-object. Use `payload.get_string`, `payload.get_int`,
/// `payload.get_bool`, `payload.get_object`, and related helpers to extract
/// values:
///
/// ```gleam
/// // Single field
/// payload.get_string(pr.raw, "mergeable_state")
/// // -> Ok("clean")
///
/// // Nested path
/// payload.get_string_at(event, ["pull_request", "user", "login"])
/// // -> Ok("octocat")
///
/// // List of objects
/// payload.get_object_list(issue.raw, "labels")
/// |> result.unwrap([])
/// |> list.filter_map(fn(label) { payload.get_string(label, "name") })
/// // -> ["bug", "help wanted"]
/// ```
pub type RawObject =
  Dict(String, Dynamic)

/// Repository decoded from the webhook event's `repository` field.
pub type Repository {
  Repository(
    /// The unique identifier of the repository.
    id: Int,
    /// The name of the repository.
    name: String,
    /// The full name of the repository (`"owner/repo"`).
    full_name: String,
    /// The owner of the repository.
    owner: GitHubUserLite,
    /// Whether the repository is private.
    private: Bool,
    /// The URL to the repository in the GitHub interface.
    html_url: String,
    /// The description of the repository.
    description: Option(String),
    /// Whether the repository is a fork.
    fork: Bool,
    /// The default branch of the repository.
    default_branch: String,
    raw: RawObject,
  )
}

/// Git author/committer identity from commit metadata.
pub type GitUser {
  GitUser(
    /// The name of the git user.
    name: Option(String),
    /// The email of the git user.
    email: Option(String),
    raw: RawObject,
  )
}

/// A lightweight GitHub user account with just the login.
pub type GitHubUserLite {
  GitHubUserLite(
    /// The login name of the user.
    login: String,
    raw: RawObject,
  )
}

/// The state of an issue or pull request.
pub type IssueState {
  Open
  Closed
}

/// The type of a git ref: a branch, a tag, or an unrecognized value.
pub type RefType {
  BranchRef
  TagRef
  /// A ref type other than `"branch"` or `"tag"`, kept as provided.
  OtherRef(String)
}

/// The state of a commit status.
pub type CommitStatusState {
  StatusPending
  StatusSuccess
  StatusFailure
  StatusError
}

/// A branch in a repository. Used to represent the head and base branches of
/// a pull request.
pub type Branch {
  Branch(
    /// The commit SHA at the tip of this branch.
    sha: String,
    /// The branch ref (e.g., `"main"` or `"fix-branch"`).
    ref: String,
    /// The label (e.g., `"owner:main"`).
    label: String,
    raw: RawObject,
  )
}

/// A commit. This is primarily used in `push` events.
pub type Commit {
  Commit(
    /// The commit SHA.
    id: String,
    /// The commit message.
    message: String,
    /// The ISO 8601 timestamp.
    timestamp: String,
    /// The commit author.
    author: GitUser,
    /// The commit committer.
    committer: GitUser,
    raw: RawObject,
  )
}

/// Pull request detail from the `pull_request` key in the event data.
pub type PullRequest {
  PullRequest(
    /// The pull request number.
    number: Int,
    /// The URL to the pull request in the GitHub interface.
    html_url: String,
    /// The title of the pull request.
    title: String,
    /// The body of the pull request.
    body: Option(String),
    /// The state of the pull request.
    state: IssueState,
    /// Whether the pull request has been merged.
    merged: Option(Bool),
    /// Whether the pull request is a draft pull request.
    draft: Bool,
    /// Whether discussion on the pull request has been locked to collaborators
    /// only.
    locked: Bool,
    /// The SHA for the commit when this pull request has been merged. Before
    /// merging, this holds the SHA of the _test_ merge commit.
    ///
    /// - If merged as a [merge commit][merge], `merge_commit_sha` represents
    ///   the SHA of the merge commit.
    /// - If merged via a [squash][squash], `merge_commit_sha` represents the
    ///   SHA of the squashed commit on the base branch.
    /// - If [rebased][rebase], `merge_commit_sha` represents the commit that
    ///   the base branch was updated to.
    ///
    /// [merge]: https://docs.github.com/articles/about-merge-methods-on-github/
    /// [squash]: https://docs.github.com/articles/about-merge-methods-on-github/#squashing-your-merge-commits
    /// [rebase]: https://docs.github.com/articles/about-merge-methods-on-github/#rebasing-and-merging-your-commits
    merge_commit_sha: Option(String),
    /// The base branch for the pull request.
    base: Branch,
    /// The head branch for the pull request.
    head: Branch,
    /// The user that opened this pull request.
    user: Option(GitHubUserLite),
    raw: RawObject,
  )
}

/// Issue detail from the `issue` key in the event data.
pub type Issue {
  Issue(
    /// The issue number.
    number: Int,
    /// The URL to the issue in the GitHub interface.
    html_url: String,
    /// The title of the issue.
    title: String,
    /// The body of the issue.
    body: Option(String),
    /// The state of the issue. Not present in all webhook variants.
    state: IssueState,
    /// Whether discussion on the issue has been locked to collaborators only.
    locked: Bool,
    /// The user that opened this issue.
    user: Option(GitHubUserLite),
    raw: RawObject,
  )
}

/// Comment detail from the `comment` key in the event data.
pub type IssueComment {
  IssueComment(
    /// The comment ID.
    id: Int,
    /// The comment body text.
    body: String,
    /// The user who wrote the comment.
    user: Option(GitHubUserLite),
    raw: RawObject,
  )
}

/// Release detail from the `release` key in the event data.
pub type Release {
  Release(
    /// The git tag name (e.g., `"v1.0.0"`).
    tag_name: String,
    /// The branch, tag, or SHA the release targets.
    target_commitish: String,
    /// The release name.
    name: Option(String),
    /// Whether this is a draft release.
    draft: Bool,
    /// Whether this is a pre-release.
    prerelease: Bool,
    /// The release body/notes in markdown.
    body: Option(String),
    /// The release author.
    author: Option(GitHubUserLite),
    raw: RawObject,
  )
}

/// Workflow run detail from the `workflow_run` key in the event data.
pub type WorkflowRun {
  WorkflowRun(
    /// The workflow run ID.
    id: Int,
    /// The workflow name.
    name: Option(String),
    /// The head branch.
    head_branch: Option(String),
    /// The head SHA.
    head_sha: String,
    /// The current status.
    ///
    /// Webhook variants differ, but values include `"requested"`, `"queued"`,
    /// `"pending"`, `"waiting"`, `"in_progress"`, and `"completed"`. Required
    /// but nullable.
    status: Option(String),
    /// The conclusion, if completed: `"success"`, `"failure"`,
    /// `"cancelled"`, etc.
    conclusion: Option(String),
    /// The event that triggered this workflow.
    event: String,
    raw: RawObject,
  )
}

/// Deployment detail from the `deployment` key in the event data.
pub type Deployment {
  Deployment(
    /// The deployment ID.
    id: Int,
    /// The ref that was deployed.
    ref: String,
    /// The commit SHA that was deployed.
    sha: String,
    /// The environment name.
    environment: String,
    /// The deployment description.
    description: Option(String),
    /// The user who triggered the deployment.
    creator: Option(GitHubUserLite),
    raw: RawObject,
  )
}

/// A `pull_request` or `pull_request_target` webhook event.
pub type PullRequestEvent {
  PullRequestEvent(
    /// The event action (e.g., `"opened"`, `"closed"`, `"synchronize"`).
    action: String,
    /// The pull request number (top-level event field).
    number: Int,
    /// The pull request detail.
    pull_request: PullRequest,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// An `issues` webhook event.
pub type IssuesEvent {
  IssuesEvent(
    /// The event action (e.g., `"opened"`, `"edited"`, `"closed"`).
    action: String,
    /// The issue detail.
    issue: Issue,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// An `issue_comment` webhook event.
pub type IssueCommentEvent {
  IssueCommentEvent(
    /// The event action (e.g., `"created"`, `"edited"`, `"deleted"`).
    action: String,
    /// The comment detail.
    comment: IssueComment,
    /// The issue or pull request the comment belongs to.
    issue: Issue,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `push` webhook event.
pub type PushEvent {
  PushEvent(
    /// The full git ref that was pushed (e.g., `"refs/heads/main"`).
    ref: String,
    /// The SHA of the most recent commit on `ref` before the push.
    before: String,
    /// The SHA of the most recent commit on `ref` after the push.
    after: String,
    /// Whether this push created the ref.
    created: Bool,
    /// Whether this push deleted the ref.
    deleted: Bool,
    /// Whether this push was a force push.
    forced: Bool,
    /// The base ref, if applicable. Required but nullable.
    base_ref: Option(String),
    /// URL showing the changes in this push.
    compare: String,
    /// The pushed commits. Includes a maximum of 2048 commits.
    commits: List(Commit),
    /// The tip commit of the push. Null when a branch is deleted.
    head_commit: Option(Commit),
    /// The user who pushed (git identity with `name` and `email`).
    pusher: GitUser,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `release` webhook event.
pub type ReleaseEvent {
  ReleaseEvent(
    /// The event action (e.g., `"published"`, `"created"`, `"edited"`).
    action: String,
    /// The release detail.
    release: Release,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `workflow_run` webhook event.
pub type WorkflowRunEvent {
  WorkflowRunEvent(
    /// The event action (e.g., `"requested"`, `"completed"`).
    action: String,
    /// The workflow run detail.
    workflow_run: WorkflowRun,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `deployment` webhook event.
pub type DeploymentEvent {
  DeploymentEvent(
    /// The event action (e.g., `"created"`).
    action: String,
    /// The deployment detail.
    deployment: Deployment,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `create` webhook event (branch or tag created).
pub type CreateEvent {
  CreateEvent(
    /// The git ref (branch or tag name).
    ref: String,
    /// The type of ref.
    ref_type: RefType,
    /// The name of the default branch.
    master_branch: String,
    /// The repository description.
    description: Option(String),
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `delete` webhook event (branch or tag deleted).
pub type DeleteEvent {
  DeleteEvent(
    /// The git ref (branch or tag name).
    ref: String,
    /// The type of ref.
    ref_type: RefType,
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

/// A `status` webhook event (commit status update).
pub type StatusEvent {
  StatusEvent(
    /// The commit SHA.
    sha: String,
    /// The status state.
    state: CommitStatusState,
    /// The status context (e.g., CI system name).
    context: String,
    /// The status description.
    description: Option(String),
    /// The target URL for the status.
    target_url: Option(String),
    /// The repository where the event occurred.
    repository: RawObject,
    /// The user that triggered the event.
    sender: GitHubUserLite,
    raw: RawObject,
  )
}

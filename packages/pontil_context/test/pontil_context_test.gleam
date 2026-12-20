import envoy
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleeunit
import pontil/context
import pontil/context/error
import pontil/context/payload
import pontil/context/types
import simplifile

pub fn main() {
  clean_env()
  gleeunit.main()
}

const env_vars = [
  "GITHUB_EVENT_PATH", "GITHUB_EVENT_NAME", "GITHUB_SHA", "GITHUB_REF",
  "GITHUB_WORKFLOW", "GITHUB_ACTION", "GITHUB_ACTION_REF",
  "GITHUB_ACTION_REPOSITORY", "GITHUB_ACTOR", "GITHUB_ACTOR_ID",
  "GITHUB_BASE_REF", "GITHUB_HEAD_REF", "GITHUB_JOB", "GITHUB_REF_PROTECTED",
  "GITHUB_RUN_ATTEMPT", "GITHUB_RUN_NUMBER", "GITHUB_RUN_ID", "GITHUB_API_URL",
  "GITHUB_SERVER_URL", "GITHUB_GRAPHQL_URL", "GITHUB_REPOSITORY",
  "GITHUB_REPOSITORY_ID", "GITHUB_REPOSITORY_OWNER_ID",
  "GITHUB_TRIGGERING_ACTOR", "GITHUB_WORKSPACE", "GITHUB_REF_NAME",
  "GITHUB_REF_TYPE", "GITHUB_WORKFLOW_REF", "GITHUB_WORKFLOW_SHA",
  "GITEA_ACTIONS", "GITEA_API_URL", "GITEA_GRAPHQL_URL", "GITEA_SERVER_URL",
]

fn clean_env() {
  unset_all(env_vars)
}

fn unset_all(vars: List(String)) -> Nil {
  case vars {
    [] -> Nil
    [name, ..rest] -> {
      envoy.unset(name)
      unset_all(rest)
    }
  }
}

fn with_env(vars: List(#(String, String)), body: fn() -> a) -> a {
  clean_env()
  set_all(vars)
  let result = body()
  clean_env()
  result
}

fn set_all(vars: List(#(String, String))) -> Nil {
  case vars {
    [] -> Nil
    [#(k, v), ..rest] -> {
      envoy.set(k, v)
      set_all(rest)
    }
  }
}

const temp_dir = "test/_temp"

fn with_payload(contents: String, body: fn() -> a) -> a {
  let path = temp_dir <> "/event.json"
  let assert Ok(Nil) = simplifile.create_directory_all(temp_dir)
  let assert Ok(Nil) = simplifile.write(path, contents)
  envoy.set("GITHUB_EVENT_PATH", path)
  let result = body()
  let _ = simplifile.delete(path)
  result
}

fn with_fixture(name: String, body: fn() -> a) -> a {
  use <- with_env([
    #("GITHUB_EVENT_PATH", "test/fixtures/" <> name <> ".json"),
  ])
  body()
}

fn test_repo() -> json.Json {
  json.object([
    #("id", json.int(1)),
    #("name", json.string("my-repo")),
    #("full_name", json.string("octocat/my-repo")),
    #("owner", json.object([#("login", json.string("octocat"))])),
    #("private", json.bool(False)),
    #("html_url", json.string("https://github.com/octocat/my-repo")),
    #("description", json.string("A test repo")),
    #("fork", json.bool(False)),
    #("default_branch", json.string("main")),
  ])
}

fn test_sender() -> json.Json {
  json.object([#("login", json.string("octocat"))])
}

pub fn context_reads_string_env_vars_test() {
  use <- with_env([
    #("GITHUB_EVENT_NAME", "push"),
    #("GITHUB_SHA", "abc123"),
    #("GITHUB_REF", "refs/heads/main"),
    #("GITHUB_REF_NAME", "main"),
    #("GITHUB_REF_TYPE", "branch"),
    #("GITHUB_WORKFLOW", "CI"),
    #(
      "GITHUB_WORKFLOW_REF",
      "octocat/my-repo/.github/workflows/ci.yml@refs/heads/main",
    ),
    #("GITHUB_WORKFLOW_SHA", "abc123"),
    #("GITHUB_ACTION", "run"),
    #("GITHUB_ACTION_REF", "v1"),
    #("GITHUB_ACTION_REPOSITORY", "octocat/example-action"),
    #("GITHUB_ACTOR", "octocat"),
    #("GITHUB_ACTOR_ID", "1234567"),
    #("GITHUB_BASE_REF", "main"),
    #("GITHUB_HEAD_REF", "feature-branch"),
    #("GITHUB_JOB", "build"),
    #("GITHUB_REPOSITORY_ID", "123456789"),
    #("GITHUB_REPOSITORY_OWNER_ID", "1234567"),
    #("GITHUB_TRIGGERING_ACTOR", "hubot"),
    #("GITHUB_WORKSPACE", "/home/runner/work/my-repo/my-repo"),
  ])
  let ctx = context.new()
  assert ctx.event_name == "push"
  assert ctx.sha == "abc123"
  assert ctx.ref == "refs/heads/main"
  assert ctx.ref_name == "main"
  assert ctx.ref_type == Some(types.BranchRef)
  assert ctx.workflow == "CI"
  assert ctx.workflow_ref
    == "octocat/my-repo/.github/workflows/ci.yml@refs/heads/main"
  assert ctx.workflow_sha == "abc123"
  assert ctx.action == "run"
  assert ctx.action_ref == "v1"
  assert ctx.action_repository == "octocat/example-action"
  assert ctx.actor == "octocat"
  assert ctx.actor_id == "1234567"
  assert ctx.base_ref == "main"
  assert ctx.head_ref == "feature-branch"
  assert ctx.job == "build"
  assert ctx.repository_id == "123456789"
  assert ctx.repository_owner_id == "1234567"
  assert ctx.triggering_actor == "hubot"
  assert ctx.workspace == "/home/runner/work/my-repo/my-repo"
}

pub fn context_defaults_strings_to_empty_test() {
  use <- with_env([])
  let ctx = context.new()
  assert ctx.event_name == ""
  assert ctx.sha == ""
  assert ctx.ref == ""
  assert ctx.ref_name == ""
  assert ctx.ref_protected == None
  assert ctx.ref_type == None
  assert ctx.action_ref == ""
  assert ctx.action_repository == ""
  assert ctx.actor_id == ""
  assert ctx.base_ref == ""
  assert ctx.head_ref == ""
  assert ctx.repository_id == ""
  assert ctx.repository_owner_id == ""
  assert ctx.triggering_actor == ""
  assert ctx.workflow_ref == ""
  assert ctx.workflow_sha == ""
  assert ctx.workspace == ""
}

pub fn context_reads_int_env_vars_test() {
  use <- with_env([
    #("GITHUB_RUN_ATTEMPT", "3"),
    #("GITHUB_RUN_NUMBER", "42"),
    #("GITHUB_RUN_ID", "123456"),
  ])
  let ctx = context.new()
  assert ctx.run_attempt == 3
  assert ctx.run_number == 42
  assert ctx.run_id == 123_456
}

pub fn context_defaults_ints_to_zero_test() {
  use <- with_env([])
  let ctx = context.new()
  assert ctx.run_attempt == 0
  assert ctx.run_number == 0
  assert ctx.run_id == 0
}

pub fn context_unparsable_int_defaults_to_zero_test() {
  use <- with_env([#("GITHUB_RUN_ID", "not-a-number")])
  let ctx = context.new()
  assert ctx.run_id == 0
}

pub fn context_url_defaults_test() {
  use <- with_env([])
  let ctx = context.new()
  assert ctx.api_url == "https://api.github.com"
  assert ctx.server_url == "https://github.com"
  assert ctx.graphql_url == "https://api.github.com/graphql"
}

pub fn context_url_overrides_test() {
  use <- with_env([
    #("GITHUB_API_URL", "https://ghe.example.com/api/v3"),
    #("GITHUB_SERVER_URL", "https://ghe.example.com"),
    #("GITHUB_GRAPHQL_URL", "https://ghe.example.com/api/graphql"),
  ])
  let ctx = context.new()
  assert ctx.api_url == "https://ghe.example.com/api/v3"
  assert ctx.server_url == "https://ghe.example.com"
  assert ctx.graphql_url == "https://ghe.example.com/api/graphql"
}

pub fn event_loads_from_file_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\",\"number\":42}")
  let assert Ok(ev) = payload.event()
  assert dict.size(ev) == 2
  let assert Ok(action) = dict.get(ev, "action")
  assert decode.run(action, decode.string) == Ok("opened")
}

pub fn event_missing_path_test() {
  use <- with_env([])
  assert payload.event() == Error(error.MissingEventPath)
}

pub fn event_file_missing_test() {
  use <- with_env([#("GITHUB_EVENT_PATH", "/nonexistent/path.json")])
  let assert Error(error.EventReadError(_)) = payload.event()
}

pub fn event_invalid_json_test() {
  use <- with_env([])
  use <- with_payload("not json {{{")
  let assert Error(error.EventParseError(_)) = payload.event()
}

pub fn captured_create_event_test() {
  use <- with_fixture("create")
  let assert Ok(ev) = payload.event()
  let assert Ok(create) = payload.event_to_create("create", ev)
  assert create.ref == "remove-env-capture"
  assert create.ref_type == types.BranchRef
  assert create.master_branch == "main"
  assert create.description == None
}

pub fn captured_create_tag_event_test() {
  use <- with_fixture("create_tag")
  let assert Ok(ev) = payload.event()
  let assert Ok(create) = payload.event_to_create("create", ev)
  assert create.ref == "v1.0.0"
  assert create.ref_type == types.TagRef
  assert create.master_branch == "main"
  assert create.description == None
}

pub fn captured_delete_event_test() {
  use <- with_fixture("delete")
  let assert Ok(ev) = payload.event()
  let assert Ok(delete) = payload.event_to_delete("delete", ev)
  assert delete.ref == "remove-env-capture"
  assert delete.ref_type == types.BranchRef
}

pub fn captured_issue_comment_event_test() {
  use <- with_fixture("issue_comment")
  let assert Ok(ev) = payload.event()
  let assert Ok(issue_comment) =
    payload.event_to_issue_comment("issue_comment", ev)
  assert issue_comment.action == "created"
  assert issue_comment.comment.body == "comment"
  let assert Some(comment_user) = issue_comment.comment.user
  assert comment_user.login == "octocat"
  assert issue_comment.issue.number == 4
  assert issue_comment.issue.title == "qqq"
}

pub fn captured_issues_event_test() {
  use <- with_fixture("issues")
  let assert Ok(ev) = payload.event()
  let assert Ok(issues) = payload.event_to_issues("issues", ev)
  assert issues.action == "opened"
  assert issues.issue.number == 2
  assert issues.issue.title == "xyz"
  assert issues.issue.body == None
  assert issues.issue.state == types.Open
  assert issues.issue.locked == False
}

pub fn captured_pull_request_event_test() {
  use <- with_fixture("pull_request")
  let assert Ok(ev) = payload.event()
  let assert Ok(pr_event) = payload.event_to_pull_request("pull_request", ev)
  assert pr_event.action == "opened"
  assert pr_event.number == 1
  let pr = pr_event.pull_request
  assert pr.title == "remove env capture"
  assert pr.body == None
  assert pr.state == types.Open
  assert pr.merged == Some(False)
  assert pr.draft == False
  assert pr.merge_commit_sha == None
  assert pr.base.ref == "main"
  assert pr.head.ref == "remove-env-capture"
}

pub fn captured_push_event_test() {
  use <- with_fixture("push")
  let assert Ok(ev) = payload.event()
  let assert Ok(push) = payload.event_to_push("push", ev)
  assert push.ref == "refs/heads/main"
  assert push.before == "76a9d862971b76a1886280cb9ff8ece011baa6f2"
  assert push.after == "941d0a5d7d8b79c0bbe28f713c2757ba5ae13f18"
  assert push.created == False
  assert push.deleted == False
  assert push.forced == False
  assert push.base_ref == None
  let assert [commit] = push.commits
  assert commit.message == "capture-context"
  assert commit.author.name == Some("Octo Cat")
  let assert Some(head_commit) = push.head_commit
  assert head_commit.id == commit.id
  assert push.pusher.name == Some("octocat")
}

pub fn captured_push_tag_event_test() {
  use <- with_fixture("push_tag")
  let assert Ok(ev) = payload.event()
  let assert Ok(push) = payload.event_to_push("push", ev)
  assert push.ref == "refs/tags/v1.0.0"
  assert push.before == "0000000000000000000000000000000000000000"
  assert push.after == "f0d3a2e6f63ded21458023615e9c9a9e97182a4f"
  assert push.created == True
  assert push.deleted == False
  assert push.forced == False
  assert push.base_ref == Some("refs/heads/main")
  assert push.commits == []
  let assert Some(head_commit) = push.head_commit
  assert head_commit.message == "remove env capture"
}

pub fn captured_release_event_test() {
  use <- with_fixture("release")
  let assert Ok(ev) = payload.event()
  let assert Ok(release_event) = payload.event_to_release("release", ev)
  assert release_event.action == "published"
  let release = release_event.release
  assert release.tag_name == "v1.0.0"
  assert release.target_commitish == "main"
  assert release.name == Some("v1.0.0")
  let assert Some(body) = release.body
  assert body != ""
  assert release.draft == False
  assert release.prerelease == False
  let assert Some(author) = release.author
  assert author.login == "octocat"
}

pub fn synthetic_workflow_run_event_test() {
  use <- with_fixture("workflow_run")
  let assert Ok(ev) = payload.event()
  let assert Ok(wf_event) = payload.event_to_workflow_run("workflow_run", ev)
  assert wf_event.action == "completed"
  let wf = wf_event.workflow_run
  assert wf.id == 123_456
  assert wf.name == None
  assert wf.head_branch == None
  assert wf.head_sha == "abc123"
  assert wf.status == Some("completed")
  assert wf.conclusion == None
  assert wf.event == "push"
}

pub fn synthetic_deployment_event_test() {
  use <- with_fixture("deployment")
  let assert Ok(ev) = payload.event()
  let assert Ok(dep_event) = payload.event_to_deployment("deployment", ev)
  assert dep_event.action == "created"
  let dep = dep_event.deployment
  assert dep.id == 777
  assert dep.ref == "main"
  assert dep.sha == "abc123"
  assert dep.environment == "production"
  assert dep.description == None
  assert dep.creator == None
}

pub fn synthetic_status_event_test() {
  use <- with_fixture("status")
  let assert Ok(ev) = payload.event()
  let assert Ok(status) = payload.event_to_status("status", ev)
  assert status.sha == "abc123"
  assert status.state == types.StatusSuccess
  assert status.context == "ci/tests"
  assert status.description == None
  assert status.target_url == None
}

pub fn context_repo_from_env_var_test() {
  use <- with_env([#("GITHUB_REPOSITORY", "octocat/hello-world")])
  let ctx = context.new()
  let assert Some(repo) = ctx.repo
  assert repo.owner == "octocat"
  assert repo.name == "hello-world"
  assert repo.full_name == "octocat/hello-world"
}

pub fn context_repo_from_event_fallback_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(json.object([#("repository", test_repo())])),
  )
  let ctx = context.new()
  assert ctx.repo == None
  let assert Ok(ev) = payload.event()
  let ctx = context.set_context_repo_from_event(ctx, ev)
  let assert Some(repo) = ctx.repo
  assert repo.owner == "octocat"
  assert repo.name == "my-repo"
  assert repo.full_name == "octocat/my-repo"
}

pub fn context_repo_empty_when_missing_test() {
  use <- with_env([])
  let ctx = context.new()
  assert ctx.repo == None
}

pub fn context_repo_malformed_test() {
  use <- with_env([#("GITHUB_REPOSITORY", "no-slash-here")])
  let ctx = context.new()
  assert ctx.repo == None
}

pub fn is_push_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "push")])
  let ctx = context.new()
  assert context.is_push(ctx) == True
  assert context.is_pull_request(ctx) == False
}

pub fn is_pull_request_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "pull_request")])
  let ctx = context.new()
  assert context.is_pull_request(ctx) == True
  assert context.is_push(ctx) == False
}

pub fn is_pull_request_target_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "pull_request_target")])
  let ctx = context.new()
  assert context.is_pull_request_target(ctx) == True
  assert context.is_pull_request(ctx) == False
}

pub fn is_issues_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issues")])
  assert context.is_issues(context.new()) == True
}

pub fn is_issue_comment_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issue_comment")])
  assert context.is_issue_comment(context.new()) == True
}

pub fn is_workflow_dispatch_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "workflow_dispatch")])
  assert context.is_workflow_dispatch(context.new()) == True
}

pub fn event_to_pull_request_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("number", json.int(42)),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          json.object([
            #("number", json.int(42)),
            #("html_url", json.string("https://github.com/o/r/pull/42")),
            #("title", json.string("Fix things")),
            #("body", json.string("fix stuff")),
            #("state", json.string("open")),
            #("merged", json.bool(False)),
            #("draft", json.bool(True)),
            #("locked", json.bool(False)),
            #("merge_commit_sha", json.null()),
            #("user", json.object([#("login", json.string("author"))])),
            #(
              "base",
              json.object([
                #("sha", json.string("aaa")),
                #("ref", json.string("main")),
                #("label", json.string("o:main")),
              ]),
            ),
            #(
              "head",
              json.object([
                #("sha", json.string("bbb")),
                #("ref", json.string("fix-branch")),
                #("label", json.string("o:fix-branch")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(pr_event) =
    payload.event_to_pull_request(event_name: "pull_request", event: ev)
  assert pr_event.action == "opened"
  assert pr_event.number == 42
  assert pr_event.sender.login == "octocat"
  let pr = pr_event.pull_request
  assert pr.number == 42
  assert pr.html_url == "https://github.com/o/r/pull/42"
  assert pr.title == "Fix things"
  assert pr.body == Some("fix stuff")
  assert pr.state == types.Open
  assert pr.merged == Some(False)
  assert pr.draft == True
  assert pr.base.sha == "aaa"
  assert pr.base.ref == "main"
  assert pr.head.sha == "bbb"
  assert pr.head.ref == "fix-branch"
}

pub fn event_to_pull_request_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("push")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["pull_request"], "pull_request")) =
    payload.event_to_pull_request(event_name: "pull_request", event: ev)
}

pub fn event_to_pull_request_body_null_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("number", json.int(1)),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          json.object([
            #("number", json.int(1)),
            #("html_url", json.string("https://github.com/o/r/pull/1")),
            #("title", json.string("Test")),
            #("body", json.null()),
            #("state", json.string("open")),
            #("merged", json.null()),
            #("locked", json.bool(False)),
            #("merge_commit_sha", json.null()),
            #("user", json.null()),
            #(
              "base",
              json.object([
                #("sha", json.string("a")),
                #("ref", json.string("main")),
              ]),
            ),
            #(
              "head",
              json.object([
                #("sha", json.string("b")),
                #("ref", json.string("fix")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(pr_event) =
    payload.event_to_pull_request(event_name: "pull_request", event: ev)
  let pr = pr_event.pull_request
  assert pr.body == None
  assert pr.merge_commit_sha == None
  assert pr.merged == None
  assert pr.user == None
}

pub fn event_to_issues_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "issue",
          json.object([
            #("number", json.int(7)),
            #("html_url", json.string("https://github.com/o/r/issues/7")),
            #("title", json.string("Bug")),
            #("body", json.string("bug report")),
            #("state", json.string("open")),
            #("user", json.object([#("login", json.string("reporter"))])),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(iss_event) =
    payload.event_to_issues(event_name: "issues", event: ev)
  assert iss_event.action == "opened"
  let iss = iss_event.issue
  assert iss.number == 7
  assert iss.html_url == "https://github.com/o/r/issues/7"
  assert iss.title == "Bug"
  assert iss.body == Some("bug report")
  assert iss.state == types.Open
}

pub fn event_to_issues_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("push")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["issue"], "issues")) =
    payload.event_to_issues(event_name: "issues", event: ev)
}

pub fn event_to_push_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "push")])
  use <- with_payload(
    json.to_string(
      json.object([
        #("ref", json.string("refs/heads/main")),
        #("before", json.string("aaa111")),
        #("after", json.string("bbb222")),
        #("forced", json.bool(True)),
        #("created", json.bool(False)),
        #("deleted", json.bool(False)),
        #("base_ref", json.null()),
        #("compare", json.string("https://github.com/o/r/compare/aaa...bbb")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pusher",
          json.object([
            #("name", json.string("octocat")),
            #("email", json.string("octocat@github.com")),
          ]),
        ),
        #(
          "commits",
          json.preprocessed_array([
            json.object([
              #("id", json.string("bbb222")),
              #("message", json.string("Fix bug")),
              #("timestamp", json.string("2025-01-24T10:30:00-05:00")),
              #(
                "author",
                json.object([
                  #("name", json.string("John")),
                  #("email", json.string("john@example.com")),
                ]),
              ),
              #(
                "committer",
                json.object([
                  #("name", json.string("Jane")),
                  #("email", json.string("jane@example.com")),
                ]),
              ),
            ]),
          ]),
        ),
        #(
          "head_commit",
          json.object([
            #("id", json.string("bbb222")),
            #("message", json.string("Fix bug")),
            #("timestamp", json.string("2025-01-24T10:30:00-05:00")),
            #(
              "author",
              json.object([
                #("name", json.string("John")),
                #("email", json.string("john@example.com")),
              ]),
            ),
            #(
              "committer",
              json.object([
                #("name", json.string("Jane")),
                #("email", json.string("jane@example.com")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  )
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  let assert Ok(push) =
    payload.event_to_push(event_name: ctx.event_name, event: ev)
  assert push.ref == "refs/heads/main"
  assert push.before == "aaa111"
  assert push.after == "bbb222"
  assert push.forced == True
  assert push.created == False
  assert push.deleted == False
  assert push.compare == "https://github.com/o/r/compare/aaa...bbb"
  assert push.base_ref == None
  assert push.pusher.name == Some("octocat")
  assert push.pusher.email == Some("octocat@github.com")
  assert push.sender.login == "octocat"
  let assert [commit] = push.commits
  assert commit.id == "bbb222"
  assert commit.message == "Fix bug"
  assert commit.author.name == Some("John")
  assert commit.committer.name == Some("Jane")
  let assert Some(hc) = push.head_commit
  assert hc.id == "bbb222"
}

pub fn event_to_push_wrong_event_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issues")])
  use <- with_payload("{\"action\":\"opened\"}")
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  assert payload.event_to_push(event_name: ctx.event_name, event: ev)
    == Error(error.InvalidEventConversion(expected: "push", provided: "issues"))
}

pub fn event_to_release_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("published")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "release",
          json.object([
            #("tag_name", json.string("v1.0.0")),
            #("target_commitish", json.string("main")),
            #("name", json.string("Version 1.0.0")),
            #("draft", json.bool(False)),
            #("prerelease", json.bool(True)),
            #("body", json.string("Release notes")),
            #("author", json.object([#("login", json.string("releaser"))])),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(rel_event) =
    payload.event_to_release(event_name: "release", event: ev)
  assert rel_event.action == "published"
  let rel = rel_event.release
  assert rel.tag_name == "v1.0.0"
  assert rel.target_commitish == "main"
  assert rel.name == Some("Version 1.0.0")
  assert rel.draft == False
  assert rel.prerelease == True
  assert rel.body == Some("Release notes")
  let assert Some(author) = rel.author
  assert author.login == "releaser"
}

pub fn event_to_release_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("push")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["release"], "release")) =
    payload.event_to_release(event_name: "release", event: ev)
}

pub fn event_to_issue_comment_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("created")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "comment",
          json.object([
            #("id", json.int(999)),
            #("body", json.string("LGTM")),
            #("user", json.object([#("login", json.string("reviewer"))])),
          ]),
        ),
        #(
          "issue",
          json.object([
            #("number", json.int(42)),
            #("html_url", json.string("https://github.com/o/r/issues/42")),
            #("title", json.string("Fix bug")),
            #("body", json.null()),
            #("user", json.null()),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(ic_event) =
    payload.event_to_issue_comment(event_name: "issue_comment", event: ev)
  assert ic_event.action == "created"
  assert ic_event.comment.id == 999
  assert ic_event.comment.body == "LGTM"
  let assert Some(comment_user) = ic_event.comment.user
  assert comment_user.login == "reviewer"
  assert ic_event.issue.number == 42
  assert ic_event.issue.title == "Fix bug"
}

pub fn event_to_issue_comment_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["comment"], "issue_comment")) =
    payload.event_to_issue_comment(event_name: "issue_comment", event: ev)
}

pub fn event_to_workflow_run_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("completed")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "workflow_run",
          json.object([
            #("id", json.int(12_345)),
            #("name", json.string("CI")),
            #("head_branch", json.string("main")),
            #("head_sha", json.string("abc123")),
            #("status", json.string("completed")),
            #("conclusion", json.string("success")),
            #("event", json.string("push")),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(wf_event) =
    payload.event_to_workflow_run(event_name: "workflow_run", event: ev)
  assert wf_event.action == "completed"
  let wf = wf_event.workflow_run
  assert wf.id == 12_345
  assert wf.name == Some("CI")
  assert wf.head_branch == Some("main")
  assert wf.status == Some("completed")
  assert wf.conclusion == Some("success")
  assert wf.event == "push"
}

pub fn event_to_workflow_run_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["workflow_run"], "workflow_run")) =
    payload.event_to_workflow_run(event_name: "workflow_run", event: ev)
}

pub fn event_to_deployment_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("created")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "deployment",
          json.object([
            #("id", json.int(777)),
            #("ref", json.string("main")),
            #("sha", json.string("abc123")),
            #("environment", json.string("production")),
            #("description", json.string("Deploy v1")),
            #("creator", json.object([#("login", json.string("deployer"))])),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(dep_event) =
    payload.event_to_deployment(event_name: "deployment", event: ev)
  assert dep_event.action == "created"
  let dep = dep_event.deployment
  assert dep.id == 777
  assert dep.ref == "main"
  assert dep.sha == "abc123"
  assert dep.environment == "production"
  let assert Some(creator) = dep.creator
  assert creator.login == "deployer"
}

pub fn event_to_deployment_missing_key_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.MissingEventField(["deployment"], "deployment")) =
    payload.event_to_deployment(event_name: "deployment", event: ev)
}

pub fn event_to_create_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "create")])
  use <- with_payload(
    json.to_string(
      json.object([
        #("ref", json.string("feature-branch")),
        #("ref_type", json.string("branch")),
        #("master_branch", json.string("main")),
        #("description", json.string("My repo")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  let assert Ok(create) =
    payload.event_to_create(event_name: ctx.event_name, event: ev)
  assert create.ref == "feature-branch"
  assert create.ref_type == types.BranchRef
  assert create.master_branch == "main"
  assert create.description == Some("My repo")
  assert create.sender.login == "octocat"
}

pub fn event_to_create_wrong_event_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issues")])
  use <- with_payload("{\"action\":\"opened\"}")
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  assert payload.event_to_create(event_name: ctx.event_name, event: ev)
    == Error(error.InvalidEventConversion(
      expected: "create",
      provided: "issues",
    ))
}

pub fn event_to_delete_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "delete")])
  use <- with_payload(
    json.to_string(
      json.object([
        #("ref", json.string("old-branch")),
        #("ref_type", json.string("branch")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  let assert Ok(del) =
    payload.event_to_delete(event_name: ctx.event_name, event: ev)
  assert del.ref == "old-branch"
  assert del.ref_type == types.BranchRef
}

pub fn event_to_delete_wrong_event_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issues")])
  use <- with_payload("{\"action\":\"opened\"}")
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  assert payload.event_to_delete(event_name: ctx.event_name, event: ev)
    == Error(error.InvalidEventConversion(
      expected: "delete",
      provided: "issues",
    ))
}

pub fn event_to_status_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "status")])
  use <- with_payload(
    json.to_string(
      json.object([
        #("sha", json.string("abc123")),
        #("state", json.string("success")),
        #("context", json.string("ci/tests")),
        #("description", json.string("All tests passed")),
        #("target_url", json.string("https://ci.example.com/123")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  let assert Ok(status) =
    payload.event_to_status(event_name: ctx.event_name, event: ev)
  assert status.sha == "abc123"
  assert status.state == types.StatusSuccess
  assert status.context == "ci/tests"
  assert status.description == Some("All tests passed")
  assert status.target_url == Some("https://ci.example.com/123")
}

pub fn event_to_status_wrong_event_test() {
  use <- with_env([#("GITHUB_EVENT_NAME", "issues")])
  use <- with_payload("{\"action\":\"opened\"}")
  let ctx = context.new()
  let assert Ok(ev) = payload.event()
  assert payload.event_to_status(event_name: ctx.event_name, event: ev)
    == Error(error.InvalidEventConversion(
      expected: "status",
      provided: "issues",
    ))
}

pub fn get_repository_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(json.object([#("repository", test_repo())])),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(repo_raw) = payload.get_object(ev, "repository")
  let assert Ok(repo) = payload.raw_to_repository(repo_raw)
  assert repo.id == 1
  assert repo.name == "my-repo"
  assert repo.full_name == "octocat/my-repo"
  assert repo.owner.login == "octocat"
  assert repo.private == False
  assert repo.html_url == "https://github.com/octocat/my-repo"
  assert repo.description == Some("A test repo")
  assert repo.fork == False
  assert repo.default_branch == "main"
}

pub fn describe_error_missing_field_test() {
  assert context.describe_error(error.MissingEventField(
      ["pull_request"],
      "pull_request",
    ))
    == "Payload for event pull_request is missing a required field: pull_request"
}

pub fn describe_error_nested_path_test() {
  assert context.describe_error(error.InvalidEventField(
      path: ["pull_request", "base", "sha"],
      found: "Nil",
      expected: "String",
      event_name: "pull_request_target",
    ))
    == "Payload for event pull_request_target has field pull_request.base.sha of type Nil which is not String"
}

pub fn describe_error_raw_object_test() {
  assert context.describe_error(error.RawObjectKeyMissing(path: []))
    == "Key not found: (empty path)"
  assert context.describe_error(error.RawObjectKeyMissing(path: ["a", "b"]))
    == "Key not found: a.b"
  assert context.describe_error(error.RawObjectInvalidType(
      path: ["count"],
      found: "Int",
      expected: "String",
    ))
    == "Value at key count is Int, not String"
  assert context.describe_error(error.MissingEventPath)
    == "The event data cannot be loaded because GITHUB_EVENT_PATH is unset"
  assert context.describe_error(error.EventParseError(json.UnexpectedEndOfInput))
    == "Failed to parse webhook event JSON"
}

pub fn describe_error_conversion_test() {
  assert context.describe_error(error.InvalidEventConversion(
      expected: "push",
      provided: "issues",
    ))
    == "Cannot convert event to push: event is issues"
}

pub fn get_string_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\",\"count\":42}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string(ev, "action") == Ok("opened")
}

pub fn get_string_missing_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\"}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) =
    payload.get_string(ev, "nope")
}

pub fn get_string_wrong_type_test() {
  use <- with_env([])
  use <- with_payload("{\"count\":42}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectInvalidType(_, _, _)) =
    payload.get_string(ev, "count")
}

pub fn get_int_test() {
  use <- with_env([])
  use <- with_payload("{\"count\":42}")
  let assert Ok(ev) = payload.event()
  assert payload.get_int(ev, "count") == Ok(42)
}

pub fn get_int_missing_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\"}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) = payload.get_int(ev, "count")
}

pub fn get_bool_test() {
  use <- with_env([])
  use <- with_payload("{\"draft\":true}")
  let assert Ok(ev) = payload.event()
  assert payload.get_bool(ev, "draft") == Ok(True)
}

pub fn get_bool_missing_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\"}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) = payload.get_bool(ev, "draft")
}

pub fn get_object_test() {
  use <- with_env([])
  use <- with_payload("{\"user\":{\"login\":\"octocat\"}}")
  let assert Ok(ev) = payload.event()
  let assert Ok(user) = payload.get_object(ev, "user")
  assert payload.get_string(user, "login") == Ok("octocat")
}

pub fn get_object_missing_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\"}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) =
    payload.get_object(ev, "user")
}

pub fn get_list_test() {
  use <- with_env([])
  use <- with_payload("{\"items\":[1,2,3]}")
  let assert Ok(ev) = payload.event()
  let assert Ok(items) = payload.get_list(ev, "items")
  assert list.length(items) == 3
}

pub fn get_string_list_test() {
  use <- with_env([])
  use <- with_payload("{\"added\":[\"a.js\",\"b.js\"]}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string_list(ev, "added") == Ok(["a.js", "b.js"])
}

pub fn get_string_list_empty_test() {
  use <- with_env([])
  use <- with_payload("{\"removed\":[]}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string_list(ev, "removed") == Ok([])
}

pub fn get_object_list_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #(
          "labels",
          json.preprocessed_array([
            json.object([#("name", json.string("bug"))]),
            json.object([#("name", json.string("help wanted"))]),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Ok(labels) = payload.get_object_list(ev, "labels")
  assert list.length(labels) == 2
  let assert Ok(first) = list.first(labels)
  assert payload.get_string(first, "name") == Ok("bug")
}

pub fn get_string_at_test() {
  use <- with_env([])
  use <- with_payload("{\"user\":{\"profile\":{\"name\":\"Octocat\"}}}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string_at(ev, ["user", "profile", "name"]) == Ok("Octocat")
}

pub fn get_string_at_missing_test() {
  use <- with_env([])
  use <- with_payload("{\"user\":{\"login\":\"octocat\"}}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) =
    payload.get_string_at(ev, ["user", "profile", "name"])
}

pub fn get_string_at_empty_path_test() {
  use <- with_env([])
  use <- with_payload("{\"action\":\"opened\"}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectKeyMissing(_)) = payload.get_string_at(ev, [])
}

pub fn get_int_at_test() {
  use <- with_env([])
  use <- with_payload("{\"issue\":{\"number\":7}}")
  let assert Ok(ev) = payload.event()
  assert payload.get_int_at(ev, ["issue", "number"]) == Ok(7)
}

pub fn get_bool_at_test() {
  use <- with_env([])
  use <- with_payload("{\"pull_request\":{\"draft\":true}}")
  let assert Ok(ev) = payload.event()
  assert payload.get_bool_at(ev, ["pull_request", "draft"]) == Ok(True)
}

pub fn get_object_at_test() {
  use <- with_env([])
  use <- with_payload("{\"pull_request\":{\"user\":{\"login\":\"octocat\"}}}")
  let assert Ok(ev) = payload.event()
  let assert Ok(user) = payload.get_object_at(ev, ["pull_request", "user"])
  assert payload.get_string(user, "login") == Ok("octocat")
}

pub fn load_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("number", json.int(1)),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          json.object([
            #("number", json.int(1)),
            #("html_url", json.string("https://github.com/o/r/pull/1")),
            #("title", json.string("Test")),
            #("body", json.null()),
            #("state", json.string("open")),
            #("merged", json.null()),
            #("locked", json.bool(False)),
            #("merge_commit_sha", json.null()),
            #("user", json.null()),
            #(
              "base",
              json.object([
                #("sha", json.string("a")),
                #("ref", json.string("main")),
              ]),
            ),
            #(
              "head",
              json.object([
                #("sha", json.string("b")),
                #("ref", json.string("fix")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(pr_event) =
    payload.load_event(
      event_name: "pull_request",
      converter: payload.event_to_pull_request,
    )
  assert pr_event.action == "opened"
  assert pr_event.pull_request.base.sha == "a"
}

pub fn load_event_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
      ]),
    ),
  )
  let assert Error(error.InvalidEventConversion(_, _)) =
    payload.load_event(event_name: "issues", converter: payload.event_to_push)
}

pub fn load_event_missing_path_test() {
  use <- with_env([])
  let assert Error(error.MissingEventPath) =
    payload.load_event(event_name: "push", converter: payload.event_to_push)
}

pub fn event_to_pull_request_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          json.object([
            #("number", json.int(1)),
            #("html_url", json.string("u")),
            #("title", json.string("t")),
            #("body", json.null()),
            #("state", json.string("open")),
            #("merged", json.null()),
            #("locked", json.bool(False)),
            #("merge_commit_sha", json.null()),
            #("user", json.null()),
            #(
              "base",
              json.object([
                #("sha", json.string("a")),
                #("ref", json.string("m")),
              ]),
            ),
            #(
              "head",
              json.object([
                #("sha", json.string("b")),
                #("ref", json.string("f")),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "pull_request, pull_request_target",
    provided: "push",
  )) = payload.event_to_pull_request(event_name: "push", event: ev)
}

pub fn event_to_issues_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "issue",
          json.object([
            #("number", json.int(1)),
            #("html_url", json.string("u")),
            #("title", json.string("t")),
            #("body", json.null()),
            #("user", json.null()),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "issues",
    provided: "push",
  )) = payload.event_to_issues(event_name: "push", event: ev)
}

pub fn event_to_issue_comment_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("created")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "comment",
          json.object([
            #("id", json.int(1)),
            #("body", json.string("hi")),
            #("user", json.null()),
          ]),
        ),
        #(
          "issue",
          json.object([
            #("number", json.int(1)),
            #("html_url", json.string("u")),
            #("title", json.string("t")),
            #("body", json.null()),
            #("user", json.null()),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "issue_comment",
    provided: "push",
  )) = payload.event_to_issue_comment(event_name: "push", event: ev)
}

pub fn event_to_release_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("published")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "release",
          json.object([
            #("tag_name", json.string("v1")),
            #("target_commitish", json.string("main")),
            #("name", json.null()),
            #("draft", json.bool(False)),
            #("prerelease", json.bool(False)),
            #("body", json.null()),
            #("author", json.null()),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "release",
    provided: "push",
  )) = payload.event_to_release(event_name: "push", event: ev)
}

pub fn event_to_workflow_run_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("completed")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "workflow_run",
          json.object([
            #("id", json.int(1)),
            #("name", json.null()),
            #("head_branch", json.null()),
            #("head_sha", json.string("abc")),
            #("status", json.string("completed")),
            #("conclusion", json.null()),
            #("event", json.string("push")),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "workflow_run",
    provided: "push",
  )) = payload.event_to_workflow_run(event_name: "push", event: ev)
}

pub fn event_to_deployment_wrong_event_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("created")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "deployment",
          json.object([
            #("id", json.int(1)),
            #("ref", json.string("main")),
            #("sha", json.string("abc")),
            #("environment", json.string("prod")),
            #("description", json.null()),
            #("creator", json.null()),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventConversion(
    expected: "deployment",
    provided: "push",
  )) = payload.event_to_deployment(event_name: "push", event: ev)
}

fn minimal_pull_request(base: json.Json) -> json.Json {
  json.object([
    #("number", json.int(1)),
    #("html_url", json.string("u")),
    #("title", json.string("t")),
    #("body", json.null()),
    #("state", json.string("open")),
    #("merged", json.null()),
    #("locked", json.bool(False)),
    #("merge_commit_sha", json.null()),
    #("user", json.null()),
    #("base", base),
    #(
      "head",
      json.object([#("sha", json.string("b")), #("ref", json.string("f"))]),
    ),
  ])
}

pub fn event_to_pull_request_target_nested_missing_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.string("opened")),
        #("number", json.int(1)),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          minimal_pull_request(json.object([#("ref", json.string("main"))])),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  assert payload.event_to_pull_request(
      event_name: "pull_request_target",
      event: ev,
    )
    == Error(error.MissingEventField(
      path: ["pull_request", "base", "sha"],
      event_name: "pull_request_target",
    ))
}

pub fn event_to_pull_request_null_is_invalid_not_missing_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("action", json.null()),
        #("number", json.int(1)),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #(
          "pull_request",
          minimal_pull_request(
            json.object([
              #("sha", json.string("a")),
              #("ref", json.string("main")),
            ]),
          ),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  assert payload.event_to_pull_request(event_name: "pull_request", event: ev)
    == Error(error.InvalidEventField(
      path: ["action"],
      found: "Nil",
      expected: "String",
      event_name: "pull_request",
    ))
}

pub fn event_to_push_commit_index_path_test() {
  use <- with_env([])
  use <- with_payload(
    json.to_string(
      json.object([
        #("ref", json.string("refs/heads/main")),
        #("before", json.string("a")),
        #("after", json.string("b")),
        #("forced", json.bool(False)),
        #("created", json.bool(False)),
        #("deleted", json.bool(False)),
        #("base_ref", json.null()),
        #("compare", json.string("c")),
        #("repository", test_repo()),
        #("sender", test_sender()),
        #("pusher", json.object([])),
        #("head_commit", json.null()),
        #(
          "commits",
          json.preprocessed_array([
            json.object([]),
            json.object([#("author", json.string("not a user"))]),
          ]),
        ),
      ]),
    ),
  )
  let assert Ok(ev) = payload.event()
  let assert Error(error.InvalidEventField(
    path: ["commits", "1", "author"],
    expected: "Dict",
    event_name: "push",
    ..,
  )) = payload.event_to_push(event_name: "push", event: ev)
}

pub fn raw_to_repository_nested_missing_test() {
  let assert Ok(raw) =
    json.parse(
      json.to_string(
        json.object([
          #("id", json.int(1)),
          #("name", json.string("r")),
          #("full_name", json.string("o/r")),
          #("owner", json.object([])),
          #("private", json.bool(False)),
          #("html_url", json.string("u")),
          #("description", json.null()),
          #("fork", json.bool(False)),
          #("default_branch", json.string("main")),
        ]),
      ),
      decode.dict(decode.string, decode.dynamic),
    )
  assert payload.raw_to_repository(raw)
    == Error(error.RawObjectKeyMissing(path: ["owner", "login"]))
}

pub fn get_string_at_reports_missing_path_test() {
  use <- with_env([])
  use <- with_payload("{\"user\":{\"login\":\"octocat\"}}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string_at(ev, ["user", "profile", "name"])
    == Error(error.RawObjectKeyMissing(path: ["user", "profile"]))
  assert payload.get_string_at(ev, ["nobody", "login"])
    == Error(error.RawObjectKeyMissing(path: ["nobody"]))
}

pub fn get_string_at_through_non_object_test() {
  use <- with_env([])
  use <- with_payload("{\"user\":{\"login\":\"octocat\"}}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectInvalidType(
    path: ["user", "login"],
    expected: "Dict",
    found: "String",
  )) = payload.get_string_at(ev, ["user", "login", "name"])
}

pub fn get_string_null_is_invalid_type_test() {
  use <- with_env([])
  use <- with_payload("{\"body\":null}")
  let assert Ok(ev) = payload.event()
  assert payload.get_string(ev, "body")
    == Error(error.RawObjectInvalidType(
      path: ["body"],
      found: "Nil",
      expected: "String",
    ))
}

pub fn get_object_list_index_path_test() {
  use <- with_env([])
  use <- with_payload("{\"labels\":[{\"name\":\"bug\"},\"oops\"]}")
  let assert Ok(ev) = payload.event()
  let assert Error(error.RawObjectInvalidType(
    path: ["labels", "1"],
    expected: "Dict",
    found: "String",
  )) = payload.get_object_list(ev, "labels")
}

pub fn server_type_test() {
  {
    use <- with_env([])
    assert context.server_type() == context.GitHub
  }
  {
    use <- with_env([#("GITHUB_SERVER_URL", "https://octo.ghe.com")])
    assert context.server_type() == context.GitHub
  }
  {
    use <- with_env([#("GITHUB_SERVER_URL", "http://github.localhost")])
    assert context.server_type() == context.GitHub
  }
  {
    use <- with_env([#("GITHUB_SERVER_URL", "https://GHE.Example.com")])
    assert context.server_type() == context.GHES
  }
  {
    use <- with_env([#("GITHUB_SERVER_URL", "not a url")])
    assert context.server_type() == context.OtherServer("not a url")
  }
  {
    use <- with_env([#("GITEA_ACTIONS", "true")])
    assert context.server_type() == context.Gitea
  }
}

pub fn gitea_urls_test() {
  use <- with_env([
    #("GITEA_ACTIONS", "true"),
    #("GITEA_API_URL", "https://gitea.example.com/api/v1"),
    #("GITEA_SERVER_URL", "https://gitea.example.com"),
    #("GITHUB_API_URL", "https://wrong.example.com"),
    #("GITHUB_SERVER_URL", "https://wrong.example.com"),
    #("GITHUB_GRAPHQL_URL", "https://wrong.example.com/graphql"),
  ])
  let ctx = context.new()
  assert context.is_gitea() == True
  assert ctx.server_type == context.Gitea
  assert ctx.api_url == "https://gitea.example.com/api/v1"
  assert ctx.server_url == "https://gitea.example.com"
  assert ctx.graphql_url == ""
}

pub fn gitea_requires_exact_true_test() {
  use <- with_env([#("GITEA_ACTIONS", "1")])
  assert context.is_gitea() == False
}

pub fn ref_type_from_env_test() {
  {
    use <- with_env([#("GITHUB_REF_TYPE", "tag")])
    assert context.ref_type() == Some(types.TagRef)
  }
  {
    use <- with_env([#("GITHUB_REF_TYPE", "commit")])
    assert context.ref_type() == Some(types.OtherRef("commit"))
  }
  {
    use <- with_env([#("GITHUB_REF_TYPE", "")])
    assert context.ref_type() == None
  }
}

pub fn ref_protected_from_env_test() {
  {
    use <- with_env([#("GITHUB_REF_PROTECTED", "true")])
    let ctx = context.new()
    assert ctx.ref_protected == Some(True)
    assert context.ref_protected() == Some(True)
  }
  {
    use <- with_env([#("GITHUB_REF_PROTECTED", "false")])
    assert context.ref_protected() == Some(False)
  }
  {
    use <- with_env([#("GITHUB_REF_PROTECTED", "")])
    assert context.ref_protected() == None
  }
  {
    use <- with_env([#("GITHUB_REF_PROTECTED", "yes")])
    assert context.ref_protected() == None
  }
}

pub fn event_to_create_other_ref_type_test() {
  use <- with_env([])
  use <- with_payload(create_payload(json.string("commit")))
  let assert Ok(ev) = payload.event()
  let assert Ok(create) =
    payload.event_to_create(event_name: "create", event: ev)
  assert create.ref_type == types.OtherRef("commit")
}

pub fn event_to_create_non_string_ref_type_test() {
  use <- with_env([])
  use <- with_payload(create_payload(json.int(1)))
  let assert Ok(ev) = payload.event()
  assert payload.event_to_create(event_name: "create", event: ev)
    == Error(error.InvalidEventField(
      path: ["ref_type"],
      found: "Int",
      expected: "String",
      event_name: "create",
    ))
}

fn create_payload(ref_type: json.Json) -> String {
  json.to_string(
    json.object([
      #("ref", json.string("v1")),
      #("ref_type", ref_type),
      #("master_branch", json.string("main")),
      #("description", json.null()),
      #("repository", test_repo()),
      #("sender", test_sender()),
    ]),
  )
}

const event_names = [
  "push", "pull_request", "pull_request_target", "issues", "issue_comment",
  "workflow_dispatch", "release", "workflow_run", "deployment", "create",
  "delete", "status",
]

fn predicates() -> List(#(String, fn() -> Bool, fn(context.Context) -> Bool)) {
  [
    #("push", context.event_is_push, context.is_push),
    #("pull_request", context.event_is_pull_request, context.is_pull_request),
    #(
      "pull_request_target",
      context.event_is_pull_request_target,
      context.is_pull_request_target,
    ),
    #("issues", context.event_is_issues, context.is_issues),
    #("issue_comment", context.event_is_issue_comment, context.is_issue_comment),
    #(
      "workflow_dispatch",
      context.event_is_workflow_dispatch,
      context.is_workflow_dispatch,
    ),
    #("release", context.event_is_release, context.is_release),
    #("workflow_run", context.event_is_workflow_run, context.is_workflow_run),
    #("deployment", context.event_is_deployment, context.is_deployment),
    #("create", context.event_is_create, context.is_create),
    #("delete", context.event_is_delete, context.is_delete),
    #("status", context.event_is_status, context.is_status),
  ]
}

pub fn event_predicates_test() {
  use name <- list.each(event_names)
  use <- with_env([#("GITHUB_EVENT_NAME", name)])
  let ctx = context.new()
  use #(pred_name, from_env, from_ctx) <- list.each(predicates())
  assert from_env() == { pred_name == name }
  assert from_ctx(ctx) == { pred_name == name }
}

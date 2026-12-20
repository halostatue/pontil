import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{DecodeError}
import gleam/list
import gleam/option.{None, Some}
import pontil/context/internal/decode as decoders
import pontil/context/types

fn obj(entries: List(#(String, Dynamic))) -> Dynamic {
  entries
  |> list.map(fn(entry) { #(dynamic.string(entry.0), entry.1) })
  |> dynamic.properties
}

fn s(value: String) -> Dynamic {
  dynamic.string(value)
}

pub fn from_raw_round_trip_test() {
  let raw = dict.from_list([#("a", s("x")), #("b", dynamic.int(1))])
  assert decode.run(decoders.from_raw(raw), decoders.raw_decoder()) == Ok(raw)
}

pub fn raw_decoder_rejects_non_object_test() {
  let assert Error([DecodeError(expected: "Dict", found: "String", path: [])]) =
    decode.run(s("nope"), decoders.raw_decoder())
}

pub fn issue_state_decoder_test() {
  assert decode.run(s("open"), decoders.issue_state_decoder()) == Ok(types.Open)
  assert decode.run(s("closed"), decoders.issue_state_decoder())
    == Ok(types.Closed)
  let assert Error([DecodeError(expected: "IssueState", ..)]) =
    decode.run(s("merged"), decoders.issue_state_decoder())
}

pub fn github_user_lite_decoder_requires_login_test() {
  let assert Error([
    DecodeError(expected: "Field", found: "Nothing", path: ["login"]),
  ]) = decode.run(obj([]), decoders.github_user_lite_decoder())
}

pub fn git_user_decoder_defaults_test() {
  let assert Ok(user) = decode.run(obj([]), decoders.git_user_decoder())
  assert user.name == None
  assert user.email == None

  let assert Ok(user) =
    decode.run(
      obj([#("name", dynamic.nil()), #("email", s("a@b.c"))]),
      decoders.git_user_decoder(),
    )
  assert user.name == None
  assert user.email == Some("a@b.c")
}

pub fn branch_decoder_label_default_test() {
  let assert Ok(branch) =
    decode.run(
      obj([#("sha", s("abc")), #("ref", s("main"))]),
      decoders.branch_decoder(),
    )
  assert branch.label == ""
}

pub fn commit_decoder_defaults_test() {
  let assert Ok(commit) = decode.run(obj([]), decoders.commit_decoder())
  assert commit.id == ""
  assert commit.message == ""
  assert commit.timestamp == ""
  assert commit.author == types.GitUser(None, None, dict.new())
  assert commit.committer == types.GitUser(None, None, dict.new())
}

pub fn issue_decoder_defaults_test() {
  let assert Ok(issue) =
    decode.run(
      obj([
        #("number", dynamic.int(1)),
        #("html_url", s("u")),
        #("title", s("t")),
        #("body", dynamic.nil()),
        #("user", dynamic.nil()),
      ]),
      decoders.issue_decoder(),
    )
  assert issue.state == types.Open
  assert issue.locked == False
  assert issue.body == None
  assert issue.user == None
}

pub fn pull_request_decoder_nested_error_path_test() {
  let branch = obj([#("ref", s("main"))])
  let assert Error([DecodeError(expected: "Field", found: "Nothing", path:), ..]) =
    decode.run(
      obj([
        #("number", dynamic.int(1)),
        #("html_url", s("u")),
        #("title", s("t")),
        #("body", dynamic.nil()),
        #("state", s("open")),
        #("merged", dynamic.nil()),
        #("locked", dynamic.bool(False)),
        #("merge_commit_sha", dynamic.nil()),
        #("base", branch),
        #("head", obj([#("sha", s("b")), #("ref", s("f"))])),
        #("user", dynamic.nil()),
      ]),
      decoders.pull_request_decoder(),
    )
  assert path == ["base", "sha"]
}

pub fn repository_decoder_test() {
  let assert Ok(repo) =
    decode.run(
      obj([
        #("id", dynamic.int(1)),
        #("name", s("r")),
        #("full_name", s("o/r")),
        #("owner", obj([#("login", s("o"))])),
        #("private", dynamic.bool(True)),
        #("html_url", s("u")),
        #("description", dynamic.nil()),
        #("fork", dynamic.bool(False)),
        #("default_branch", s("main")),
      ]),
      decoders.repository_decoder(),
    )
  assert repo.owner.login == "o"
  assert repo.private == True
  assert repo.description == None
}

pub fn repository_decoder_requires_description_test() {
  let assert Error([DecodeError(expected: "Field", path: ["description"], ..)]) =
    decode.run(
      obj([
        #("id", dynamic.int(1)),
        #("name", s("r")),
        #("full_name", s("o/r")),
        #("owner", obj([#("login", s("o"))])),
        #("private", dynamic.bool(True)),
        #("html_url", s("u")),
        #("fork", dynamic.bool(False)),
        #("default_branch", s("main")),
      ]),
      decoders.repository_decoder(),
    )
}

pub fn push_event_decoder_list_index_path_test() {
  let assert Error([DecodeError(expected: "Dict", found: "String", path:), ..]) =
    decode.run(
      obj([
        #("ref", s("refs/heads/main")),
        #("before", s("a")),
        #("after", s("b")),
        #("compare", s("c")),
        #("created", dynamic.bool(False)),
        #("deleted", dynamic.bool(False)),
        #("forced", dynamic.bool(False)),
        #("base_ref", dynamic.nil()),
        #("commits", dynamic.list([obj([]), s("not a commit")])),
        #("head_commit", dynamic.nil()),
        #("pusher", obj([])),
        #("repository", obj([])),
        #("sender", obj([#("login", s("o"))])),
      ]),
      decoders.push_event_decoder(),
    )
  assert path == ["commits", "1"]
}

pub fn push_event_decoder_requires_nullable_base_ref_test() {
  let assert Error([DecodeError(expected: "Field", found: "Nothing", path:), ..]) =
    decode.run(
      obj([
        #("ref", s("refs/heads/main")),
        #("before", s("a")),
        #("after", s("b")),
        #("compare", s("c")),
        #("created", dynamic.bool(False)),
        #("deleted", dynamic.bool(False)),
        #("forced", dynamic.bool(False)),
        #("commits", dynamic.list([])),
        #("head_commit", dynamic.nil()),
        #("pusher", obj([])),
        #("repository", obj([])),
        #("sender", obj([#("login", s("o"))])),
      ]),
      decoders.push_event_decoder(),
    )
  assert path == ["base_ref"]
}

pub fn ref_type_decoder_test() {
  assert decode.run(s("branch"), decoders.ref_type_decoder())
    == Ok(types.BranchRef)
  assert decode.run(s("tag"), decoders.ref_type_decoder()) == Ok(types.TagRef)
  assert decode.run(s("commit"), decoders.ref_type_decoder())
    == Ok(types.OtherRef("commit"))
  let assert Error([DecodeError(expected: "String", found: "Int", ..)]) =
    decode.run(dynamic.int(1), decoders.ref_type_decoder())
}

pub fn commit_status_state_decoder_test() {
  assert decode.run(s("pending"), decoders.commit_status_state_decoder())
    == Ok(types.StatusPending)
  assert decode.run(s("success"), decoders.commit_status_state_decoder())
    == Ok(types.StatusSuccess)
  assert decode.run(s("failure"), decoders.commit_status_state_decoder())
    == Ok(types.StatusFailure)
  assert decode.run(s("error"), decoders.commit_status_state_decoder())
    == Ok(types.StatusError)
  let assert Error([DecodeError(expected: "CommitStatusState", ..)]) =
    decode.run(s("cancelled"), decoders.commit_status_state_decoder())
}

fn workflow_run(status: Dynamic) -> Dynamic {
  obj([
    #("id", dynamic.int(1)),
    #("name", dynamic.nil()),
    #("head_branch", dynamic.nil()),
    #("head_sha", s("abc")),
    #("status", status),
    #("conclusion", dynamic.nil()),
    #("event", s("push")),
  ])
}

pub fn workflow_run_decoder_null_status_test() {
  let assert Ok(run) =
    decode.run(workflow_run(dynamic.nil()), decoders.workflow_run_decoder())
  assert run.status == None
}

pub fn workflow_run_decoder_requires_status_test() {
  let assert Error([DecodeError(expected: "Field", path: ["status"], ..)]) =
    decode.run(
      obj([
        #("id", dynamic.int(1)),
        #("name", dynamic.nil()),
        #("head_branch", dynamic.nil()),
        #("head_sha", s("abc")),
        #("conclusion", dynamic.nil()),
        #("event", s("push")),
      ]),
      decoders.workflow_run_decoder(),
    )
}

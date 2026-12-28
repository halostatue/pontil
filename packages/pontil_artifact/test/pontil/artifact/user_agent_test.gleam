import envoy
import gleam/string
import pontil/artifact/client
import pontil/artifact/test_support
import simplifile

fn package_version(lines: List(String)) -> String {
  case lines {
    [] -> ""
    [line, ..rest] ->
      case string.split(line, on: " = ") {
        ["version", value] -> string.replace(value, each: "\"", with: "")
        _ -> package_version(rest)
      }
  }
}

pub fn version_constant_matches_gleam_toml_test() {
  test_support.clean_environment()
  let assert Ok(contents) = simplifile.read("gleam.toml")
  assert client.version == package_version(string.split(contents, on: "\n"))
}

pub fn default_user_agent_omits_empty_orchestration_id_test() {
  test_support.clean_environment()
  assert "pontil_artifact/" <> client.version == client.new().user_agent

  envoy.set("ACTIONS_ORCHESTRATION_ID", "")
  assert "pontil_artifact/" <> client.version == client.new().user_agent
  envoy.unset("ACTIONS_ORCHESTRATION_ID")
}

pub fn default_user_agent_sanitizes_orchestration_id_test() {
  test_support.clean_environment()
  envoy.set("ACTIONS_ORCHESTRATION_ID", "abc XYZ/def@ghi")
  assert "pontil_artifact/"
    <> client.version
    <> " actions_orchestration_id/abc_XYZ_def_ghi"
    == client.new().user_agent
  envoy.unset("ACTIONS_ORCHESTRATION_ID")
}

pub fn user_agent_setter_replaces_the_default_test() {
  test_support.clean_environment()
  let base = client.new()
  let configured = client.user_agent(base, with: "custom-agent/1.0")
  assert "custom-agent/1.0" == configured.user_agent
}

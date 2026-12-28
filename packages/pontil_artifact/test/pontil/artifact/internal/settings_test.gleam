import envoy
import gleam/list
import gleam/option.{None, Some}
import pontil/artifact/error.{
  InvalidEnvironmentVariable, MissingEnvironmentVariable,
}
import pontil/artifact/internal/settings
import pontil/artifact/test_support
import take

fn clean() {
  test_support.clean_environment()
}

pub fn upload_timeout_defaults_and_reads_override_test() {
  clean()
  assert Ok(300_000) == settings.upload_timeout()
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", "12345")
  assert Ok(12_345) == settings.upload_timeout()
}

pub fn upload_timeout_rejects_invalid_value_test() {
  clean()
  let expected =
    Error(
      error.configuration(InvalidEnvironmentVariable(
        "ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS",
      )),
    )
  ["invalid", "0", "-1"]
  |> list.each(fn(value) {
    envoy.set("ACTIONS_ARTIFACT_UPLOAD_TIMEOUT_MS", value)
    assert expected == settings.upload_timeout()
  })
}

pub fn concurrency_defaults_to_five_test() {
  clean()
  assert Ok(5) == settings.upload_concurrency_for(Some(8))
}

pub fn concurrency_caps_by_cpu_count_test() {
  clean()
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY", "500")
  let #(four, four_output) =
    take.with_stdout(fn() { settings.upload_concurrency_for(Some(4)) })
  let #(five, five_output) =
    take.with_stdout(fn() { settings.upload_concurrency_for(Some(5)) })
  let #(many, many_output) =
    take.with_stdout(fn() { settings.upload_concurrency_for(Some(32)) })
  let #(unknown, unknown_output) =
    take.with_stdout(fn() { settings.upload_concurrency_for(None) })

  assert Ok(32) == four
  assert "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY is higher than the cap of 32 based on the number of cpus. Set it to the maximum value allowed.\n"
    == four_output
  assert Ok(80) == five
  assert "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY is higher than the cap of 80 based on the number of cpus. Set it to the maximum value allowed.\n"
    == five_output
  assert Ok(300) == many
  assert "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY is higher than the cap of 300 based on the number of cpus. Set it to the maximum value allowed.\n"
    == many_output
  assert Ok(32) == unknown
  assert four_output == unknown_output
}

pub fn concurrency_uses_valid_override_test() {
  clean()
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY", "10")
  let #(result, output) =
    take.with_stdout(fn() { settings.upload_concurrency_for(Some(8)) })
  assert Ok(10) == result
  assert "Set concurrency based on the value set in ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY.\n"
    == output
}

pub fn concurrency_rejects_invalid_or_zero_override_test() {
  clean()
  let expected =
    Error(
      error.configuration(InvalidEnvironmentVariable(
        "ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY",
      )),
    )
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY", "invalid")
  assert expected == settings.upload_concurrency_for(Some(8))
  envoy.set("ACTIONS_ARTIFACT_UPLOAD_CONCURRENCY", "0")
  assert expected == settings.upload_concurrency_for(Some(8))
}

pub fn maximum_artifact_count_defaults_and_reads_override_test() {
  clean()
  assert Ok(1000) == settings.max_artifact_count()
  envoy.set("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT", "250")
  assert Ok(250) == settings.max_artifact_count()
}

pub fn maximum_artifact_count_rejects_invalid_values_test() {
  clean()
  let expected =
    Error(
      error.configuration(InvalidEnvironmentVariable(
        "ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT",
      )),
    )
  ["invalid", "0", "-1"]
  |> list.each(fn(value) {
    envoy.set("ACTIONS_ARTIFACT_MAX_ARTIFACT_COUNT", value)
    assert expected == settings.max_artifact_count()
  })
}

pub fn required_environment_values_have_exact_errors_test() {
  clean()
  assert Error(
      error.configuration(MissingEnvironmentVariable("ACTIONS_RUNTIME_TOKEN")),
    )
    == settings.runtime_token()
  assert Error(
      error.configuration(MissingEnvironmentVariable("ACTIONS_RESULTS_URL")),
    )
    == settings.results_service_url()
  assert Error(
      error.configuration(MissingEnvironmentVariable("GITHUB_WORKSPACE")),
    )
    == settings.github_workspace()
}

pub fn results_service_url_keeps_only_the_origin_test() {
  clean()
  envoy.set(
    "ACTIONS_RESULTS_URL",
    "https://results.example.test:8443/some/path?query=yes#fragment",
  )
  assert Ok("https://results.example.test:8443")
    == settings.results_service_url()
}

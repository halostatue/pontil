import gleam/int
import gleam/io
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pontil/artifact/client
import pontil/artifact/internal/twirp
import pontil/artifact/test_support
import pontil/artifact/types
import take_promise

type FakeResponse {
  FakeResponse(status: Int, headers: List(#(String, String)), body: String)
}

fn prepare_environment() {
  test_support.prepare_environment(
    "runtime-token",
    "https://results.example.test",
  )
}

fn success() -> FakeResponse {
  FakeResponse(status: 200, headers: [], body: "{}")
}

fn failure(
  status: Int,
  retry_after: Option(String),
  body: String,
) -> FakeResponse {
  let headers = case retry_after {
    None -> []
    Some(value) -> [#("retry-after", value)]
  }
  FakeResponse(status:, headers:, body:)
}

fn sequence_send(responses: List(FakeResponse)) -> client.RawSend {
  let counter = test_support.new_counter()
  fn(_) {
    io.println("send")
    let item = response_at(responses, test_support.next(counter))
    test_support.response(
      status: item.status,
      headers: item.headers,
      body: item.body,
    )
    |> Ok
    |> promise.resolve
  }
}

fn response_at(responses: List(FakeResponse), index: Int) -> FakeResponse {
  case responses, index {
    [response, ..], 0 -> response
    [_, ..rest], index -> response_at(rest, index - 1)
    [], _ -> success()
  }
}

fn fake_sleep(milliseconds: Int) -> Promise(Nil) {
  io.println("sleep " <> int.to_string(milliseconds))
  promise.resolve(Nil)
}

fn config(responses: List(FakeResponse)) -> client.Client {
  let base = client.new()
  let retry =
    client.Retry(..base.retry, sleep: fake_sleep, jitter: fn() { 0.0 })
  base
  |> client.raw_send(with: sequence_send(responses))
  |> client.retry(with: retry)
}

fn recorded_sleeps(output: String) -> List(Int) {
  let lines = string.split(output, on: "\n")
  let waits =
    list.filter_map(lines, fn(line) {
      case string.split(line, on: " ") {
        ["sleep", value] ->
          case int.parse(value) {
            Ok(value) -> Ok(value)
            Error(Nil) -> Error(Nil)
          }
        _ -> Error(Nil)
      }
    })
  let retry_logs =
    list.filter(lines, string.contains(_, "Retrying request in "))

  assert list.length(waits) == list.length(retry_logs)
  list.each(waits, fn(wait) {
    let message = "Retrying request in " <> int.to_string(wait) <> " ms..."
    assert list.any(retry_logs, string.contains(_, message))
  })
  waits
}

pub fn accepts_positive_integer_retry_after_values_test() {
  run_retry_after_cases([
    #("30", 30_000),
    #("010", 10_000),
    #("10 ", 10_000),
    #(" 10 ", 10_000),
  ])
}

fn run_retry_after_cases(cases: List(#(String, Int))) -> Promise(Nil) {
  case cases {
    [] -> promise.resolve(Nil)
    [#(header, wait), ..rest] -> {
      prepare_environment()
      let settings =
        config([
          failure(429, Some(header), "{\"ok\":false}"),
          success(),
        ])
      use #(result, output) <- promise.await(
        take_promise.with_stdout(fn() {
          twirp.request(settings, types.CreateArtifact, "{}")
        }),
      )
      assert True == result.is_ok(result)
      assert [wait] == recorded_sleeps(output)
      assert 2 == test_support.count_line(output, "send")
      run_retry_after_cases(rest)
    }
  }
}

pub fn rejects_unsupported_retry_after_values_test() {
  run_unsupported_retry_after_cases([
    None,
    Some(""),
    Some(" "),
    Some("0"),
    Some("000"),
    Some("-5"),
    Some("1.5"),
    Some("1.0"),
    Some("+5"),
    Some("0x10"),
    Some("1e2"),
    Some("10seconds"),
    Some("seconds10"),
    Some("1 0"),
    Some("abc"),
    Some("Wed, 21 Oct 2015 07:28:00 GMT"),
  ])
}

fn run_unsupported_retry_after_cases(
  headers: List(Option(String)),
) -> Promise(Nil) {
  case headers {
    [] -> promise.resolve(Nil)
    [header, ..rest] -> {
      prepare_environment()
      let settings =
        config([
          failure(429, header, "{\"ok\":false}"),
          success(),
        ])
      use #(result, output) <- promise.await(
        take_promise.with_stdout(fn() {
          twirp.request(settings, types.CreateArtifact, "{}")
        }),
      )
      assert True == result.is_ok(result)
      assert [8000] == recorded_sleeps(output)
      assert 2 == test_support.count_line(output, "send")
      run_unsupported_retry_after_cases(rest)
    }
  }
}

pub fn ignores_retry_after_for_server_error_statuses_test() {
  run_server_status_cases([500, 502, 503, 504])
}

fn run_server_status_cases(statuses: List(Int)) -> Promise(Nil) {
  case statuses {
    [] -> promise.resolve(Nil)
    [status, ..rest] -> {
      prepare_environment()
      let settings =
        config([
          failure(status, Some("30"), "{\"ok\":false}"),
          success(),
        ])
      use #(result, output) <- promise.await(
        take_promise.with_stdout(fn() {
          twirp.request(settings, types.CreateArtifact, "{}")
        }),
      )
      assert True == result.is_ok(result)
      assert [8000] == recorded_sleeps(output)
      assert 2 == test_support.count_line(output, "send")
      run_server_status_cases(rest)
    }
  }
}

pub fn reads_retry_after_before_parsing_invalid_body_test() {
  prepare_environment()
  let settings =
    config([
      failure(429, Some("20"), "<html>rate limited</html>"),
      success(),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [20_000] == recorded_sleeps(output)
  promise.resolve(Nil)
}

pub fn fails_when_retry_wait_would_exceed_cap_test() {
  prepare_environment()
  let settings =
    config([
      failure(429, Some("60"), "{\"ok\":false}"),
      failure(429, Some("60"), "{\"ok\":false}"),
      failure(429, Some("60"), "{\"ok\":false}"),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_error(result)
  assert [60_000, 60_000] == recorded_sleeps(output)
  assert 3 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn fails_before_a_single_wait_over_the_cap_test() {
  prepare_environment()
  let settings =
    config([
      failure(429, Some("121"), "{\"ok\":false}"),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_error(result)
  assert [] == recorded_sleeps(output)
  assert 1 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn fails_before_a_mixed_wait_over_the_cap_test() {
  prepare_environment()
  let settings =
    config([
      failure(500, None, "{\"ok\":false}"),
      failure(429, Some("113"), "{\"ok\":false}"),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_error(result)
  assert [8000] == recorded_sleeps(output)
  assert 2 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn allows_a_single_wait_equal_to_the_cap_test() {
  prepare_environment()
  let settings =
    config([
      failure(429, Some("120"), "{\"ok\":false}"),
      success(),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [120_000] == recorded_sleeps(output)
  assert 2 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn allows_mixed_waits_equal_to_the_cap_test() {
  prepare_environment()
  let settings =
    config([
      failure(500, None, "{\"ok\":false}"),
      failure(429, Some("112"), "{\"ok\":false}"),
      success(),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [8000, 112_000] == recorded_sleeps(output)
  assert 3 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn does_not_reuse_retry_after_on_later_attempts_test() {
  prepare_environment()
  let settings =
    config([
      failure(429, Some("30"), "{\"ok\":false}"),
      failure(500, None, "{\"ok\":false}"),
      success(),
    ])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [30_000, 12_000] == recorded_sleeps(output)
  assert 3 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn stops_after_five_attempts_without_a_final_sleep_test() {
  prepare_environment()
  let limited = failure(429, Some("30"), "{\"ok\":false}")
  let settings = config([limited, limited, limited, limited, limited])
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_error(result)
  assert [30_000, 30_000, 30_000, 30_000] == recorded_sleeps(output)
  assert 5 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn uses_maximum_jitter_waits_test() {
  prepare_environment()
  let server_error = failure(500, None, "{\"ok\":false}")
  let base =
    config([
      server_error,
      server_error,
      server_error,
      server_error,
      success(),
    ])
  let settings =
    client.retry(
      base,
      with: client.Retry(..base.retry, jitter: fn() { 0.9999999 }),
    )
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [8000, 17_999, 26_999, 40_499] == recorded_sleeps(output)
  assert 5 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn custom_backoff_fails_before_exceeding_cap_test() {
  prepare_environment()
  let server_error = failure(500, None, "{\"ok\":false}")
  let base = config([server_error, server_error, server_error])
  let settings =
    client.retry(
      base,
      with: client.Retry(
        ..base.retry,
        interval_ms: 10_000,
        backoff_multiplier: 3.0,
      ),
    )
  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_error(result)
  assert [10_000, 30_000] == recorded_sleeps(output)
  assert 3 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

pub fn direct_retry_settings_are_normalised_at_use_test() {
  prepare_environment()
  let base = client.new()
  let retry =
    client.Retry(
      ..base.retry,
      max_attempts: 2,
      interval_ms: 100,
      maximum_wait_ms: 0,
      sleep: fake_sleep,
      jitter: fn() { 0.0 },
    )
  let settings =
    client.Client(..base, retry:)
    |> client.raw_send(
      with: sequence_send([
        failure(500, None, "{\"ok\":false}"),
        success(),
      ]),
    )

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      twirp.request(settings, types.CreateArtifact, "{}")
    }),
  )
  assert True == result.is_ok(result)
  assert [100] == recorded_sleeps(output)
  assert 2 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

import gleam/javascript/promise
import gleeunit
import pontil/artifact/client
import pontil/artifact/test_support

pub fn main() {
  clean_environment()
  gleeunit.main()
}

pub fn client_is_complete_reusable_configuration_test() {
  test_support.clean_environment()
  let base = client.new()
  let client =
    client.Client(
      raw_send: base.raw_send,
      retry: client.Retry(
        max_attempts: 3,
        interval_ms: 100,
        backoff_multiplier: 2.0,
        maximum_wait_ms: 500,
        sleep: fn(_) { promise.resolve(Nil) },
        jitter: fn() { 0.25 },
      ),
      user_agent: base.user_agent,
    )

  assert 3 == client.retry.max_attempts
  assert 100 == client.retry.interval_ms
  assert 2.0 == client.retry.backoff_multiplier
  assert 500 == client.retry.maximum_wait_ms
  assert 0.25 == client.retry.jitter()
}

pub fn client_setters_apply_in_pipeline_order_test() {
  test_support.clean_environment()
  let base = client.new()
  let configured =
    base
    |> client.retry(
      with: client.Retry(..base.retry, max_attempts: 3, interval_ms: 100),
    )
    |> client.retry(
      with: client.Retry(..base.retry, max_attempts: 1, interval_ms: 250),
    )
    |> client.user_agent("custom-agent/1.0")

  assert 1 == configured.retry.max_attempts
  assert 250 == configured.retry.interval_ms
  assert "custom-agent/1.0" == configured.user_agent
}

pub fn client_retry_normalises_unsafe_settings_test() {
  test_support.clean_environment()
  let base = client.new()
  let configured =
    client.retry(
      base,
      with: client.Retry(
        max_attempts: 0,
        interval_ms: -10,
        backoff_multiplier: 1.5,
        maximum_wait_ms: -5,
        sleep: fn(_) { promise.resolve(Nil) },
        jitter: fn() { 1.5 },
      ),
    )

  assert 1 == configured.retry.max_attempts
  assert 0 == configured.retry.interval_ms
  assert 1.5 == configured.retry.backoff_multiplier
  assert 0 == configured.retry.maximum_wait_ms
  assert 1.0 == configured.retry.jitter()

  let low_jitter =
    client.retry(base, with: client.Retry(..base.retry, jitter: fn() { -0.5 }))
  assert 0.0 == low_jitter.retry.jitter()
}

pub fn client_retry_raises_wait_budget_to_interval_test() {
  test_support.clean_environment()
  let base = client.new()
  let configured =
    client.retry(
      base,
      with: client.Retry(..base.retry, interval_ms: 1000, maximum_wait_ms: 1),
    )
  assert 1000 == configured.retry.maximum_wait_ms

  let preserved =
    client.retry(
      base,
      with: client.Retry(..base.retry, interval_ms: 1000, maximum_wait_ms: 2000),
    )
  assert 2000 == preserved.retry.maximum_wait_ms
}

fn clean_environment() {
  test_support.clean_environment()
  test_support.delete_temp_directory()
}

//// Client settings for artifact operations.

import gleam/bool
import gleam/fetch
import gleam/float
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pontil
import pontil/artifact/error
import pontil/artifact/types.{type RequestTarget}

/// The package version used in the default User-Agent.
pub const version = "1.0.0"

/// A function that sends a configured JavaScript Fetch request.
pub type RawSend =
  fn(fetch.FetchRequest) ->
    Promise(Result(fetch.FetchResponse, fetch.FetchError))

/// Redirect handling for a Fetch request.
pub type RedirectPolicy {
  FollowRedirects
  ManualRedirects
  ErrorOnRedirect
}

/// Per-request Fetch settings.
///
/// Initialize with `fetch_options` and set the redirect policy with `redirect`.
///
/// No other options are currently available.
pub opaque type FetchOptions {
  FetchOptions(redirect: RedirectPolicy)
}

/// Settings for finding artifacts in another workflow run or repository.
pub type FindBy {
  FindBy(
    /// A token with access to the target repository.
    token: String,
    /// The workflow run ID.
    workflow_run_id: Int,
    /// The repository owner.
    repository_owner: String,
    /// The repository name.
    repository_name: String,
  )
}

/// A function that waits for a number of milliseconds.
pub type Sleep =
  fn(Int) -> Promise(Nil)

/// A function providing a jitter adjustment for retry waits, which must return
/// a value between 0.0 and 1.0, inclusive.
pub type Jitter =
  fn() -> Float

/// Retry settings for artifact service, blob, and GitHub requests.
pub type Retry {
  Retry(
    /// The maximum number of attempts, including the first (default 5).
    max_attempts: Int,
    /// The interval in milliseconds between retry attempts (default
    /// 8 seconds). The actual delay applied is:
    ///
    ///     min = interval_ms × backoff_multiplier × attempt
    ///     max = min × backoff_multiplier
    ///     jitter × { max - min } + min
    interval_ms: Int,
    /// The multiplier applied to `interval_ms` adjusting the rate at which the
    /// applied delay interval grows. The minimum value is 1.0; values less than
    /// this will be adjusted to be this.
    ///
    /// The default multiplier is 1.5.
    backoff_multiplier: Float,
    /// The maximum total time in milliseconds to wait across all retries
    /// (default 120 seconds). It is raised to at least `interval_ms`.
    maximum_wait_ms: Int,
    sleep: Sleep,
    jitter: Jitter,
  )
}

/// Reusable settings for artifact operations.
pub type Client {
  Client(
    /// Sends a configured JavaScript Fetch request.
    raw_send: RawSend,
    /// Retry settings.
    retry: Retry,
    /// The User-Agent header sent with artifact requests.
    user_agent: String,
  )
}

/// Returns the default retry settings.
pub fn new_retry() -> Retry {
  Retry(
    max_attempts: 5,
    interval_ms: 8000,
    backoff_multiplier: 1.5,
    maximum_wait_ms: 120_000,
    sleep: promise.wait,
    jitter: float.random,
  )
}

/// Returns the default artifact settings.
pub fn new() -> Client {
  Client(
    raw_send: fetch.raw_send,
    retry: new_retry(),
    user_agent: default_user_agent(),
  )
}

/// Returns the default User-Agent, including the orchestration ID when
/// `ACTIONS_ORCHESTRATION_ID` is set.
pub fn default_user_agent() -> String {
  let base = "pontil_artifact/" <> version
  case pontil.env_get_nonempty("ACTIONS_ORCHESTRATION_ID") {
    None -> base
    Some(orchestration_id) ->
      base
      <> " actions_orchestration_id/"
      <> sanitize_orchestration_id(orchestration_id)
  }
}

/// Sets the raw Fetch send function.
pub fn raw_send(client client: Client, with sender: RawSend) -> Client {
  Client(..client, raw_send: sender)
}

/// Sets the User-Agent header for artifact requests.
///
/// This overrides the default user agent entirely. To combine the default user
/// agent with an additional value, use `default_user_agent`.
///
/// ```gleam
/// client.new()
/// |> client.user_agent(with: default_user_agent() <> "/my-action 2.3.0")
///
/// ```
pub fn user_agent(client client: Client, with value: String) -> Client {
  Client(..client, user_agent: value)
}

/// Returns the default per-request Fetch options.
pub fn fetch_options() -> FetchOptions {
  FetchOptions(redirect: FollowRedirects)
}

/// Sets redirect handling for one request.
pub fn redirect(
  options _options: FetchOptions,
  policy policy: RedirectPolicy,
) -> FetchOptions {
  FetchOptions(redirect: policy)
}

/// Sets the retry settings. Attempt counts and waits below their minimums are
/// raised, the wait budget is at least one interval, and jitter is clamped to
/// 0.0 through 1.0.
pub fn retry(client client: Client, with policy: Retry) -> Client {
  Client(..client, retry: normalise_retry(policy))
}

/// Sends a request with the client's retry policy.
@internal
pub fn dispatch(
  client client: Client,
  target target: RequestTarget,
  request request: Request(request_body),
  to_fetch_request to_fetch_request: RequestConverter(request_body),
  options options: FetchOptions,
  read read_response: ResponseReader(response_body),
  classify classify: Classifier(response_body, value),
) -> Promise(Result(value, error.PontilArtifactError)) {
  let client = Client(..client, retry: normalise_retry(client.retry))
  dispatch_attempt(
    client:,
    target:,
    request:,
    to_fetch_request:,
    options:,
    read: read_response,
    classify:,
    attempt: 0,
    total_wait_ms: 0,
  )
}

/// Returns whether an HTTP status is retryable.
@internal
pub fn is_retryable_status(status: Int) -> Bool {
  list.contains([429, 500, 502, 503, 504], status)
}

/// Returns a positive Retry-After delay in milliseconds for a 429 response.
@internal
pub fn retry_after(response: Response(body)) -> Option(Int) {
  use <- bool.guard(response.status != 429, return: None)
  case response.get_header(response, "retry-after") {
    Error(Nil) -> None
    Ok(value) -> {
      let value = string.trim(value)
      use <- bool.guard(!is_positive_integer(value), return: None)
      case int.parse(value) {
        Ok(seconds) -> Some(seconds * 1000)
        Error(Nil) -> None
      }
    }
  }
}

/// Returns the retry delay for an attempt.
@internal
pub fn delay(client client: Client, attempt attempt: Int) -> Int {
  let retry = normalise_retry(client.retry)
  let attempt = int.max(attempt, 0)
  use <- bool.guard(attempt == 0, return: retry.interval_ms)

  let multiplier =
    float.power(retry.backoff_multiplier, of: int.to_float(attempt))
    |> result.unwrap(1.0)
  let minimum = int.to_float(retry.interval_ms) *. multiplier
  let maximum = minimum *. retry.backoff_multiplier

  retry.jitter() *. { maximum -. minimum } +. minimum
  |> float.truncate
}

/// The result of classifying an HTTP response.
@internal
pub type Decision(value) {
  Success(value)
  Failure(error.RequestError)
  Retryable(error: error.RequestError, retry_after_ms: Option(Int))
}

type RequestConverter(body) =
  fn(Request(body)) -> fetch.FetchRequest

type ResponseReader(body) =
  fn(Response(fetch.FetchBody)) ->
    Promise(Result(Response(body), fetch.FetchError))

type Classifier(body, value) =
  fn(Response(body)) -> Decision(value)

fn dispatch_attempt(
  client client: Client,
  target target: RequestTarget,
  request request: Request(request_body),
  to_fetch_request to_fetch_request: RequestConverter(request_body),
  options options: FetchOptions,
  read read_response: ResponseReader(response_body),
  classify classify: Classifier(response_body, value),
  attempt attempt: Int,
  total_wait_ms total_wait_ms: Int,
) -> Promise(Result(value, error.PontilArtifactError)) {
  let fetch_request =
    request
    |> to_fetch_request
    |> configure_fetch_request(redirect_policy_name(options.redirect))
  use sent <- promise.await(client.raw_send(fetch_request))
  let response = case sent {
    Error(fetch_error) -> promise.resolve(Error(fetch_error))
    Ok(response) -> response |> fetch.from_fetch_response |> read_response
  }
  use response <- promise.await(response)

  case response {
    Error(fetch_error) ->
      retry_or_fail(
        client:,
        target:,
        request:,
        to_fetch_request:,
        options:,
        read: read_response,
        classify:,
        attempt:,
        total_wait_ms:,
        error: error.FetchError(target, request.method, fetch_error),
        retry_after_ms: None,
      )
    Ok(response) ->
      case classify(response) {
        Success(value) -> promise.resolve(Ok(value))
        Failure(request_error) ->
          promise.resolve(Error(error.request(request_error)))
        Retryable(error, retry_after_ms) ->
          retry_or_fail(
            client:,
            target:,
            request:,
            to_fetch_request:,
            options:,
            read: read_response,
            classify:,
            attempt:,
            total_wait_ms:,
            error:,
            retry_after_ms:,
          )
      }
  }
}

fn retry_or_fail(
  client client: Client,
  target target: RequestTarget,
  request request: Request(request_body),
  to_fetch_request to_fetch_request: RequestConverter(request_body),
  options options: FetchOptions,
  read read_response: ResponseReader(response_body),
  classify classify: Classifier(response_body, value),
  attempt attempt: Int,
  total_wait_ms total_wait_ms: Int,
  error request_error: error.RequestError,
  retry_after_ms retry_after_ms: Option(Int),
) -> Promise(Result(value, error.PontilArtifactError)) {
  let max_attempts = int.max(client.retry.max_attempts, 1)
  use <- bool.lazy_guard(attempt + 1 >= max_attempts, return: fn() {
    promise.resolve(
      Error(
        error.request(error.RetryExhausted(target, max_attempts, request_error)),
      ),
    )
  })

  let wait = case retry_after_ms {
    Some(milliseconds) -> milliseconds
    None -> delay(client:, attempt:)
  }
  case total_wait_ms + wait > client.retry.maximum_wait_ms {
    True ->
      promise.resolve(
        Error(
          error.request(error.RetryWaitExceeded(
            target,
            wait,
            client.retry.maximum_wait_ms,
            request_error,
          )),
        ),
      )
    False -> {
      pontil.info(
        "Attempt "
        <> int.to_string(attempt + 1)
        <> " of "
        <> int.to_string(max_attempts)
        <> " failed with error: "
        <> error.describe_cause(error.Request(request_error))
        <> ". Retrying request in "
        <> int.to_string(wait)
        <> " ms...",
      )
      use _ <- promise.await(client.retry.sleep(wait))
      dispatch_attempt(
        client:,
        target:,
        request:,
        to_fetch_request:,
        options:,
        read: read_response,
        classify:,
        attempt: attempt + 1,
        total_wait_ms: total_wait_ms + wait,
      )
    }
  }
}

fn redirect_policy_name(policy: RedirectPolicy) -> String {
  case policy {
    FollowRedirects -> "follow"
    ManualRedirects -> "manual"
    ErrorOnRedirect -> "error"
  }
}

@external(javascript, "./pontil_artifact_client_ffi.mjs", "configureRequest")
fn configure_fetch_request(
  request: fetch.FetchRequest,
  redirect: String,
) -> fetch.FetchRequest

fn is_positive_integer(value: String) -> Bool {
  value != ""
  && value
  |> string.to_graphemes
  |> list.all(fn(character) {
    list.contains(["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"], character)
  })
  && value != string.repeat("0", string.length(value))
}

fn normalise_backoff_multiplier(multiplier: Float) -> Float {
  use <- bool.guard(multiplier >=. 1.0, return: multiplier)

  pontil.warning(
    "Retry `backoff_multiplier` must be at least 1.0, got "
    <> float.to_string(multiplier),
  )
  1.0
}

fn normalise_retry(policy: Retry) -> Retry {
  let backoff_multiplier =
    normalise_backoff_multiplier(policy.backoff_multiplier)
  let interval_ms = int.max(policy.interval_ms, 0)
  let maximum_wait_ms = int.max(policy.maximum_wait_ms, interval_ms)
  let jitter = fn() { float.clamp(policy.jitter(), 0.0, 1.0) }
  Retry(
    ..policy,
    max_attempts: int.max(policy.max_attempts, 1),
    interval_ms:,
    backoff_multiplier:,
    maximum_wait_ms:,
    jitter:,
  )
}

fn sanitize_orchestration_id(value: String) -> String {
  value
  |> string.to_utf_codepoints
  |> list.map(fn(codepoint) {
    case is_user_agent_character(string.utf_codepoint_to_int(codepoint)) {
      True -> string.from_utf_codepoints([codepoint])
      False -> "_"
    }
  })
  |> string.concat
}

fn is_user_agent_character(code: Int) -> Bool {
  { code >= 48 && code <= 57 }
  || { code >= 65 && code <= 90 }
  || { code >= 97 && code <= 122 }
  || code == 45
  || code == 46
  || code == 95
}

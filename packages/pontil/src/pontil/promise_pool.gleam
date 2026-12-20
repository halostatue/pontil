//// A bounded pool for tasks returning Promises.
////
//// This pool exists because JavaScript Promises start running on creation,
//// which may result in unbounded parallelism for large workloads. Processing
//// 2 GiB of data in 8 MiB chunks would have 256 Promises to await with at
//// least 2 GiB active memory for processing those Promises.
////
//// Using `pontil/promise_pool`, the work can be constrained to a number of
//// tasks (such as 2× the number of CPUs available), keeping active memory
//// stable. The right `limit` for a pool depends on the work. A higher `limit`
//// runs more tasks at once, which helps when tasks spend time waiting on I/O,
//// but holds more items in memory: roughly `limit` times the size of one
//// item.
////
//// Pool tasks come from a producer (an unfold function) of items representing
//// work to be completed, and the promise pool ensures that at most `limit`
//// Promises are running (unresolved) at any given time. Tasks are always
//// produced serially from the unfold when there is a pool slot free for
//// execution. A producer reading a file or feeding a hash sees its input in
//// order.
////
//// ```gleam
//// promise_pool.try_map(
////   from: reader,
////   next: read_chunk,
////   limit: 5,
////   with: upload_block,
//// )
//// ```
////
//// The first error (from the producer or a task) stops the pool from starting
//// new tasks. Tasks already running are drained before the pool resolves, so
//// tasks normally finish before failure is reported. Promise rejections are
//// handled like errors and the pool is rejected with the same reason. If the
//// `map_rejection` callback is set, a promise rejection resolves the pool to
//// an `Error` instead.

import gleam/dynamic.{type Dynamic}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result

/// The settings for a pool. Create one with `new`.
pub opaque type Pool(progress, value, error) {
  Pool(
    limit: Int,
    progress_timeout: Option(#(Int, error)),
    map_rejection: Option(fn(Dynamic) -> error),
    on_progress: #(progress, fn(progress, Int, value) -> progress),
    timer: Timer,
  )
}

/// Starts a timer for the given number of milliseconds. It returns a promise
/// that resolves when the timer fires and a function that cancels the timer.
/// The promise of a cancelled timer never resolves.
pub type Timer =
  fn(Int) -> #(Promise(Nil), fn() -> Nil)

/// Runs `with` on each item from `next`, with at most `limit` tasks running at
/// a time. With a `limit` of 0 or less, tasks run one at a time.
///
/// When all tasks succeed, the result is the state `next` was last called with
/// and the task results. Task results are returned in the order `next` produced
/// the items, not in the order of task completion.
///
/// `try_map` uses the default pool settings. Create a custom pool with `new`,
/// configure it, and run the tasks on the pool with `dispatch`.
///
/// `{portable}`
pub fn try_map(
  from initial: state,
  next next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  limit limit: Int,
  with run: fn(item) -> Promise(Result(value, error)),
) -> Promise(Result(#(state, List(value)), error)) {
  new(limit)
  |> dispatch(from: initial, next:, with: run)
  |> promise.map(result.map(_, fn(done) { #(done.0, done.2) }))
}

/// Creates a pool that runs at most `limit` tasks at a time. With a `limit` of
/// 0 or less, tasks run one at a time.
///
/// `{portable}`
pub fn new(limit: Int) -> Pool(Nil, value, error) {
  Pool(
    limit: int.max(limit, 1),
    progress_timeout: None,
    map_rejection: None,
    on_progress: #(Nil, fn(progress, _, _) { progress }),
    timer: start_timer,
  )
}

/// Fails the pool with `error` when no task completes within `after`
/// milliseconds.
///
/// Each task completed restarts the timer, used to monitor the health of the
/// pool, not an individual task. When the timeout fires, running tasks are
/// abandoned rather than drained: they are probably stuck.
///
/// After an error, the pool waits no more than `after` milliseconds for other
/// running tasks to finish before abandoning them and returning the original
/// error (not `error`).
///
/// `{portable}`
pub fn progress_timeout(
  pool pool: Pool(progress, value, error),
  after milliseconds: Int,
  error error: error,
) -> Pool(progress, value, error) {
  Pool(..pool, progress_timeout: Some(#(milliseconds, error)))
}

/// Reports progress as tasks finish. After each successful task, the `with`
/// callback is called with the progress state (`from` on the first call), the
/// task's index, and the task's result.
///
/// The callback must return the new progress state.
///
/// Tasks finish in any order, so this suits totals and counts. Anything that
/// must see items in order, like a hash, belongs in `next`. When the pool
/// fails, `with` is no longer called.
///
/// ```gleam
/// promise_pool.new(5)
/// |> promise_pool.on_progress(from: 0, with: fn(uploaded, _index, block) {
///   let uploaded = uploaded + block.size
///   pontil.info("Uploaded bytes " <> int.to_string(uploaded))
///   uploaded
/// })
/// ```
///
/// `{portable}`
pub fn on_progress(
  pool pool: Pool(_, value, error),
  from initial: progress,
  with update: fn(progress, Int, value) -> progress,
) -> Pool(progress, value, error) {
  Pool(..pool, on_progress: #(initial, update))
}

/// Reports promise rejections as errors. When the producer or a task rejects,
/// the pool drains and calls `with` to resolve the rejection into a value
/// wrapped in `Error`.
///
/// If this callback isn't set, the pool rejects with the reason instead.
///
/// ```gleam
/// promise_pool.new(5)
/// |> promise_pool.map_rejection(with: fn(reason) {
///   decode.run(reason, decode.at(["message"], decode.string))
///   |> result.unwrap("unknown rejection")
///   |> TaskRejected
/// })
/// ```
///
/// `{portable}`
pub fn map_rejection(
  pool pool: Pool(progress, value, error),
  with convert: fn(Dynamic) -> error,
) -> Pool(progress, value, error) {
  Pool(..pool, map_rejection: Some(convert))
}

/// Replaces the timer used for the progress timeout.
///
/// Tests use this to control time.
///
/// `{portable}`
pub fn timer(
  pool pool: Pool(progress, value, error),
  timer timer: Timer,
) -> Pool(progress, value, error) {
  Pool(..pool, timer:)
}

/// Runs `with` on each item from `next`, using the pool's settings.
///
/// When all tasks succeed, the result is a three-tuple: the state `next` was
/// last called with, the final progress state, and the task results. Task
/// results are returned in the order `next` produced the items, not in the
/// order of task completion. If `on_progress` is unset, the final progress
/// state will be `Nil`.
///
/// ```gleam
/// promise_pool.new(5)
/// |> promise_pool.progress_timeout(after: 300_000, error: UploadStalled)
/// |> promise_pool.dispatch(from: reader, next: read_chunk, with: upload_block)
/// ```
///
/// If the pool fails, the state is dropped. Open anything that needs cleaning
/// up (such as a file) before calling `dispatch` and release it with
/// `pontil.promise_finally`.
///
/// In this example, the file is opened first and captured by `next`, so the
/// state is just the byte offset:
///
/// ```gleam
/// let file = open(path)
///
/// promise_pool.new(5)
/// |> promise_pool.dispatch(
///   from: 0,
///   next: read_chunk(file, _),
///   with: upload_block,
/// )
/// |> pontil.promise_finally(do: fn() { close(file) })
/// ```
///
/// `{portable}`
pub fn dispatch(
  pool: Pool(progress, value, error),
  from initial: state,
  next next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  with run: fn(item) -> Promise(Result(value, error)),
) -> Promise(Result(#(state, progress, List(value)), error)) {
  run_dispatch(pool, initial, next, run, None)
}

/// Runs `dispatch` and releases the latest producer state exactly once.
///
/// `release` runs after active tasks drain on success or failure. On a progress
/// timeout, abandoned tasks may still be running, so the released resource must
/// belong to the producer rather than to a task.
///
/// `{portable}`
pub fn dispatch_scoped(
  pool: Pool(progress, value, error),
  from initial: state,
  next next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  with run: fn(item) -> Promise(Result(value, error)),
  release release: fn(state) -> Nil,
) -> Promise(Result(#(state, progress, List(value)), error)) {
  run_dispatch(pool, initial, next, run, Some(release))
}

fn run_dispatch(
  pool: Pool(progress, value, error),
  initial: state,
  next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  run: fn(item) -> Promise(Result(value, error)),
  release: Option(fn(state) -> Nil),
) -> Promise(Result(#(state, progress, List(value)), error)) {
  fill(
    pool,
    next,
    run,
    Loop(
      state: initial,
      progress: pool.on_progress.0,
      next_index: 0,
      active: 0,
      in_flight: [],
      done: [],
      exhausted: False,
      release:,
    ),
  )
}

/// The default timer, using `setTimeout` and `clearTimeout`. A pending timer
/// keeps the process running.
///
/// `{portable}`
@external(javascript, "./promise_pool_ffi.mjs", "startTimer")
pub fn start_timer(milliseconds: Int) -> #(Promise(Nil), fn() -> Nil)

type Loop(state, progress, value, error) {
  Loop(
    state: state,
    progress: progress,
    next_index: Int,
    active: Int,
    in_flight: List(#(Int, Promise(Event(value, error)))),
    done: List(#(Int, value)),
    exhausted: Bool,
    release: Option(fn(state) -> Nil),
  )
}

type Event(value, error) {
  Completed(index: Int, result: Result(value, error))
  Rejected(index: Int, reason: Dynamic)
  NoProgress(error: error)
}

type Failure(error) {
  Failed(error: error)
  Rejection(reason: Dynamic)
}

fn fill(
  pool: Pool(progress, value, error),
  next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  run: fn(item) -> Promise(Result(value, error)),
  loop: Loop(state, progress, value, error),
) -> Promise(Result(#(state, progress, List(value)), error)) {
  case loop.exhausted || loop.active >= pool.limit {
    True -> wait(pool, next, run, loop)
    False -> {
      let step =
        next(loop.state)
        |> promise.map(Ok)
        |> promise.rescue(Error)

      use step <- promise.await(step)
      case step {
        Error(reason) -> drain(pool:, loop:, failure: rejection(pool, reason))
        Ok(Error(error)) -> drain(pool:, loop:, failure: Failed(error))
        Ok(Ok(None)) -> wait(pool, next, run, Loop(..loop, exhausted: True))
        Ok(Ok(Some(#(item, state)))) ->
          fill(pool, next, run, start(loop, run, item, state))
      }
    }
  }
}

fn start(
  loop: Loop(state, progress, value, error),
  run: fn(item) -> Promise(Result(value, error)),
  item: item,
  state: state,
) -> Loop(state, progress, value, error) {
  let index = loop.next_index

  // The rescue is attached as soon as the task exists, so a rejection is
  // handled even while the pool is waiting on `next` and not racing tasks.
  let task =
    run(item)
    |> promise.map(Completed(index, _))
    |> promise.rescue(Rejected(index, _))

  Loop(
    ..loop,
    state:,
    next_index: index + 1,
    active: loop.active + 1,
    in_flight: [#(index, task), ..loop.in_flight],
  )
}

fn wait(
  pool: Pool(progress, value, error),
  next: fn(state) -> Promise(Result(Option(#(item, state)), error)),
  run: fn(item) -> Promise(Result(value, error)),
  loop: Loop(state, progress, value, error),
) -> Promise(Result(#(state, progress, List(value)), error)) {
  case loop.in_flight {
    [] -> {
      release_state(loop)
      promise.resolve(Ok(#(loop.state, loop.progress, finish(loop.done))))
    }
    in_flight -> {
      // `race_list` attaches a handler to every running task on each wait,
      // which is why each completion costs O(limit).
      let tasks = promise.race_list(list.map(in_flight, pair.second))
      use event <- promise.await(race_progress_timeout(pool, tasks, NoProgress))

      case event {
        NoProgress(error) -> {
          release_state(loop)
          promise.resolve(Error(error))
        }
        Rejected(index, reason) ->
          drain(
            pool:,
            loop: Loop(..loop, in_flight: remove(in_flight, index)),
            failure: rejection(pool, reason),
          )
        Completed(index, Error(error)) ->
          drain(
            pool:,
            loop: Loop(..loop, in_flight: remove(in_flight, index)),
            failure: Failed(error),
          )
        Completed(index, Ok(value)) -> {
          let #(_, update) = pool.on_progress

          fill(
            pool,
            next,
            run,
            Loop(
              ..loop,
              progress: update(loop.progress, index, value),
              active: loop.active - 1,
              in_flight: remove(in_flight, index),
              done: [#(index, value), ..loop.done],
            ),
          )
        }
      }
    }
  }
}

fn drain(
  pool pool: Pool(progress, value, error),
  loop loop: Loop(state, progress, value, error),
  failure failure: Failure(error),
) -> Promise(Result(reason, error)) {
  case loop.in_flight {
    [] -> {
      release_state(loop)
      fail(failure)
    }
    in_flight -> {
      let tasks =
        in_flight
        |> list.map(pair.second)
        |> promise.await_list
        |> promise.map(fn(_) { Nil })

      use _ <- promise.await(race_progress_timeout(pool, tasks, fn(_) { Nil }))
      release_state(loop)
      fail(failure)
    }
  }
}

fn release_state(loop: Loop(state, progress, value, error)) -> Nil {
  option.map(loop.release, fn(release) { release(loop.state) })
  Nil
}

fn fail(failure: Failure(error)) -> Promise(Result(reason, error)) {
  case failure {
    Failed(error) -> promise.resolve(Error(error))
    Rejection(reason) -> reject(reason)
  }
}

fn rejection(
  pool: Pool(progress, value, error),
  reason: Dynamic,
) -> Failure(error) {
  case pool.map_rejection {
    Some(convert) -> Failed(convert(reason))
    None -> Rejection(reason)
  }
}

fn race_progress_timeout(
  pool: Pool(progress, value, error),
  tasks: Promise(t),
  timed_out: fn(error) -> t,
) -> Promise(t) {
  case pool.progress_timeout {
    None -> tasks
    Some(#(milliseconds, error)) -> {
      let #(fired, cancel) = pool.timer(milliseconds)

      promise.race_list([tasks, promise.map(fired, fn(_) { timed_out(error) })])
      |> promise.tap(fn(_) { cancel() })
    }
  }
}

fn remove(
  in_flight: List(#(Int, Promise(Event(value, error)))),
  index: Int,
) -> List(#(Int, Promise(Event(value, error)))) {
  list.filter(in_flight, fn(entry) { entry.0 != index })
}

fn finish(done: List(#(Int, value))) -> List(value) {
  done
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
  |> list.map(pair.second)
}

@external(javascript, "./promise_pool_ffi.mjs", "reject")
fn reject(reason: Dynamic) -> Promise(a)

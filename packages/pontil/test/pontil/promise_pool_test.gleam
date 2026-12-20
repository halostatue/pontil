import gleam/dynamic.{type Dynamic}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import pontil/promise_pool

pub fn scoped_dispatch_releases_latest_state_on_success_test() {
  let log = new_log()
  promise_pool.new(2)
  |> promise_pool.dispatch_scoped(
    from: 0,
    next: count_to(3),
    with: fn(item) { promise.resolve(Ok(item)) },
    release: fn(state) { record(log, "release " <> int.to_string(state)) },
  )
  |> promise.map(fn(result) {
    assert Ok(#(3, Nil, [0, 1, 2])) == result
    assert ["release 3"] == entries(log)
  })
}

pub fn scoped_dispatch_releases_latest_state_on_failure_test() {
  let log = new_log()
  promise_pool.new(1)
  |> promise_pool.dispatch_scoped(
    from: 0,
    next: count_to(3),
    with: fn(_item) { promise.resolve(Error("failed")) },
    release: fn(state) { record(log, "release " <> int.to_string(state)) },
  )
  |> promise.map(fn(result) {
    assert Error("failed") == result
    assert ["release 1"] == entries(log)
  })
}

pub fn scoped_dispatch_releases_state_on_producer_error_test() {
  let log = new_log()
  promise_pool.new(1)
  |> promise_pool.dispatch_scoped(
    from: 0,
    next: fn(state) {
      case state {
        0 -> promise.resolve(Ok(Some(#(0, 1))))
        _ -> promise.resolve(Error("producer failed"))
      }
    },
    with: fn(item) { promise.resolve(Ok(item)) },
    release: fn(state) { record(log, "release " <> int.to_string(state)) },
  )
  |> promise.map(fn(result) {
    assert Error("producer failed") == result
    assert ["release 1"] == entries(log)
  })
}

pub fn scoped_dispatch_releases_state_on_mapped_rejection_test() {
  let log = new_log()
  promise_pool.new(1)
  |> promise_pool.map_rejection(with: converted)
  |> promise_pool.dispatch_scoped(
    from: 0,
    next: count_to(3),
    with: rejecting_first_task(log),
    release: fn(state) { record(log, "release " <> int.to_string(state)) },
  )
  |> promise.map(fn(result) {
    assert Error("rejected: boom") == result
    assert list.contains(entries(log), "release 1")
  })
}

pub fn scoped_dispatch_releases_state_on_progress_timeout_test() {
  let log = new_log()
  let #(never, _) = promise.start()
  let immediate = fn(_) { #(promise.resolve(Nil), fn() { Nil }) }

  promise_pool.new(2)
  |> promise_pool.progress_timeout(after: 1, error: "no progress")
  |> promise_pool.timer(immediate)
  |> promise_pool.dispatch_scoped(
    from: 0,
    next: count_to(3),
    with: fn(_) { never },
    release: fn(state) { record(log, "release " <> int.to_string(state)) },
  )
  |> promise.map(fn(result: Result(#(Int, Nil, List(Int)), String)) {
    assert Error("no progress") == result
    assert ["release 2"] == entries(log)
  })
}

pub fn empty_source_returns_initial_state_test() {
  promise_pool.try_map(
    from: "state",
    next: fn(_) { promise.resolve(Ok(None)) },
    limit: 3,
    with: fn(item: Int) { promise.resolve(Ok(item)) },
  )
  |> promise.map(fn(result) {
    assert Ok(#("state", [])) == result
  })
}

pub fn results_are_in_source_order_when_completion_is_reversed_test() {
  let log = new_log()

  promise_pool.try_map(from: 0, next: count_to(5), limit: 5, with: fn(item) {
    use _ <- promise.map(promise.wait({ 5 - item } * 3))
    record(log, "end " <> int.to_string(item))
    Ok(item * 10)
  })
  |> promise.map(fn(result) {
    assert Ok(#(5, [0, 10, 20, 30, 40])) == result
    assert ["end 4", "end 3", "end 2", "end 1", "end 0"] == entries(log)
  })
}

pub fn concurrency_never_exceeds_limit_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: count_to(10),
    limit: 3,
    with: timed_task(log, fn(item) { item % 3 + 1 }),
  )
  |> promise.map(fn(result) {
    assert Ok(#(10, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])) == result
    assert 3 == max_concurrency(entries(log))
  })
}

pub fn next_is_called_serially_and_in_order_test() {
  let log = new_log()

  let next = fn(item) {
    record(log, "next-begin " <> int.to_string(item))
    use _ <- promise.map(promise.wait(1))
    record(log, "next-end " <> int.to_string(item))
    case item < 6 {
      True -> Ok(Some(#(item, item + 1)))
      False -> Ok(None)
    }
  }

  promise_pool.try_map(
    from: 0,
    next:,
    limit: 3,
    with: timed_task(log, fn(_) { 2 }),
  )
  |> promise.map(fn(result) {
    let expected =
      int.range(from: 6, to: -1, with: [], run: fn(acc, item) {
        let item = int.to_string(item)
        ["next-begin " <> item, "next-end " <> item, ..acc]
      })

    assert Ok(#(6, [0, 1, 2, 3, 4, 5])) == result
    assert expected == list.filter(entries(log), string.starts_with(_, "next-"))
  })
}

pub fn limit_of_one_is_sequential_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: logged_count_to(log, 3),
    limit: 1,
    with: timed_task(log, fn(_) { 1 }),
  )
  |> promise.map(fn(result) {
    assert Ok(#(3, [0, 1, 2])) == result
    assert [
        "next 0",
        "start 0",
        "end 0",
        "next 1",
        "start 1",
        "end 1",
        "next 2",
        "start 2",
        "end 2",
        "next 3",
      ]
      == entries(log)
  })
}

pub fn limit_below_one_is_treated_as_one_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: count_to(4),
    limit: 0,
    with: timed_task(log, fn(_) { 1 }),
  )
  |> promise.map(fn(result) {
    assert Ok(#(4, [0, 1, 2, 3])) == result
    assert 1 == max_concurrency(entries(log))
  })
}

// `next` must only run when a slot is free, so the pool never holds more than
// `limit` items. A task logs `end` just before the pool sees it finish, so the
// count of running tasks here can only be too low, never too high.
pub fn next_waits_for_a_free_slot_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: logged_count_to(log, 10),
    limit: 3,
    with: timed_task(log, fn(item) { item % 3 + 1 }),
  )
  |> promise.map(fn(result) {
    let log = entries(log)

    assert Ok(#(10, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])) == result
    assert 11 == list.count(log, string.starts_with(_, "next "))
    assert 2 == max_running_at_next(log)
  })
}

pub fn limit_above_item_count_runs_every_item_at_once_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: count_to(3),
    limit: 10,
    with: timed_task(log, fn(_) { 2 }),
  )
  |> promise.map(fn(result) {
    assert Ok(#(3, [0, 1, 2])) == result
    assert 3 == max_concurrency(entries(log))
  })
}

pub fn task_error_stops_new_tasks_and_drains_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: logged_count_to(log, 10),
    limit: 2,
    with: fn(item) {
      let delay = case item {
        0 -> 1
        _ -> 5
      }
      use _ <- promise.map(promise.wait(delay))
      record(log, "end " <> int.to_string(item))
      case item {
        0 -> Error("boom 0")
        _ -> Ok(item)
      }
    },
  )
  |> promise.map(fn(result) {
    assert Error("boom 0") == result
    assert ["next 0", "next 1", "end 0", "end 1"] == entries(log)
  })
}

pub fn next_error_stops_new_tasks_and_drains_test() {
  let log = new_log()

  let next = fn(item) {
    record(log, "next " <> int.to_string(item))
    case item {
      2 -> promise.resolve(Error("no more"))
      _ -> promise.resolve(Ok(Some(#(item, item + 1))))
    }
  }

  promise_pool.try_map(from: 0, next:, limit: 5, with: fn(item) {
    use _ <- promise.map(promise.wait(3))
    record(log, "end " <> int.to_string(item))
    Ok(item)
  })
  |> promise.map(fn(result) {
    assert Error("no more") == result
    assert ["next 0", "next 1", "next 2", "end 0", "end 1"] == entries(log)
  })
}

pub fn progress_timeout_fails_when_no_task_finishes_test() {
  let log = new_log()
  let #(never, _) = promise.start()

  let immediate = fn(milliseconds) {
    record(log, "timer " <> int.to_string(milliseconds))
    #(promise.resolve(Nil), fn() { Nil })
  }

  promise_pool.new(2)
  |> promise_pool.progress_timeout(after: 50, error: "no progress")
  |> promise_pool.timer(immediate)
  |> promise_pool.dispatch(from: 0, next: count_to(5), with: fn(_) { never })
  |> promise.map(fn(result: Result(#(Int, Nil, List(Int)), String)) {
    assert Error("no progress") == result
    assert ["timer 50"] == entries(log)
  })
}

pub fn progress_timer_is_cancelled_when_task_wins_test() {
  let log = new_log()
  let #(never, _) = promise.start()

  let recording = fn(milliseconds) {
    record(log, "timer " <> int.to_string(milliseconds))
    #(never, fn() { record(log, "cancel") })
  }

  promise_pool.new(2)
  |> promise_pool.progress_timeout(after: 1000, error: "no progress")
  |> promise_pool.timer(recording)
  |> promise_pool.dispatch(from: 0, next: count_to(3), with: fn(item) {
    promise.resolve(Ok(item))
  })
  |> promise.map(fn(result) {
    let log = entries(log)
    let timers = list.count(log, fn(entry) { entry == "timer 1000" })

    assert Ok(#(3, Nil, [0, 1, 2])) == result
    assert 3 == timers
    assert timers == list.count(log, fn(entry) { entry == "cancel" })
    assert timers + timers == list.length(log)
  })
}

pub fn progress_timeout_during_drain_returns_original_error_test() {
  let #(never, _) = promise.start()

  let immediate = fn(_) { #(promise.resolve(Nil), fn() { Nil }) }

  promise_pool.new(2)
  |> promise_pool.progress_timeout(after: 50, error: "no progress")
  |> promise_pool.timer(immediate)
  |> promise_pool.dispatch(from: 0, next: count_to(5), with: fn(item) {
    case item {
      0 -> promise.resolve(Error("boom"))
      _ -> never
    }
  })
  |> promise.map(fn(result: Result(#(Int, Nil, List(Int)), String)) {
    assert Error("boom") == result
  })
}

pub fn task_rejection_uses_map_rejection_and_drains_test() {
  let log = new_log()

  promise_pool.new(2)
  |> promise_pool.map_rejection(with: converted)
  |> promise_pool.dispatch(
    from: 0,
    next: logged_count_to(log, 10),
    with: rejecting_first_task(log),
  )
  |> promise.map(fn(result) {
    assert Error("rejected: boom") == result
    assert ["next 0", "next 1", "end 1"] == entries(log)
  })
}

pub fn task_rejection_rejects_pool_after_drain_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: logged_count_to(log, 10),
    limit: 2,
    with: rejecting_first_task(log),
  )
  |> promise.map(fn(_) { "resolved" })
  |> promise.rescue(converted)
  |> promise.map(fn(outcome) {
    assert "rejected: boom" == outcome
    assert ["next 0", "next 1", "end 1"] == entries(log)
  })
}

pub fn next_rejection_uses_map_rejection_and_drains_test() {
  let log = new_log()

  promise_pool.new(5)
  |> promise_pool.map_rejection(with: converted)
  |> promise_pool.dispatch(from: 0, next: rejecting_next(log), with: fn(item) {
    use _ <- promise.map(promise.wait(3))
    record(log, "end " <> int.to_string(item))
    Ok(item)
  })
  |> promise.map(fn(result) {
    assert Error("rejected: no more") == result
    assert ["next 0", "next 1", "next 2", "end 0", "end 1"] == entries(log)
  })
}

pub fn next_rejection_rejects_pool_after_drain_test() {
  let log = new_log()

  promise_pool.try_map(
    from: 0,
    next: rejecting_next(log),
    limit: 5,
    with: fn(item) {
      use _ <- promise.map(promise.wait(3))
      record(log, "end " <> int.to_string(item))
      Ok(item)
    },
  )
  |> promise.map(fn(_) { "resolved" })
  |> promise.rescue(converted)
  |> promise.map(fn(outcome) {
    assert "rejected: no more" == outcome
    assert ["next 0", "next 1", "next 2", "end 0", "end 1"] == entries(log)
  })
}

// Task 0 rejects while the pool waits on a slow `next`, before any race has
// attached a handler. Without the rescue at creation, Node would report an
// unhandled rejection here instead of the pool returning an error.
pub fn rejection_while_next_is_pending_is_handled_test() {
  let next = fn(item) {
    case item {
      0 -> promise.resolve(Ok(Some(#(0, 1))))
      1 -> promise.map(promise.wait(10), fn(_) { Ok(Some(#(1, 2))) })
      _ -> promise.resolve(Ok(None))
    }
  }

  promise_pool.new(2)
  |> promise_pool.map_rejection(with: converted)
  |> promise_pool.dispatch(from: 0, next:, with: fn(item) {
    case item {
      0 -> rejected("early")
      _ -> promise.resolve(Ok(item))
    }
  })
  |> promise.map(fn(result) {
    assert Error("rejected: early") == result
  })
}

pub fn on_progress_threads_state_in_completion_order_test() {
  promise_pool.new(5)
  |> promise_pool.on_progress(from: #(0, []), with: fn(progress, index, value) {
    let #(total, order) = progress
    #(total + value, list.append(order, [index]))
  })
  |> promise_pool.dispatch(from: 0, next: count_to(5), with: fn(item) {
    use _ <- promise.map(promise.wait({ 5 - item } * 3))
    Ok(item * 10)
  })
  |> promise.map(fn(result) {
    assert Ok(#(5, #(100, [4, 3, 2, 1, 0]), [0, 10, 20, 30, 40])) == result
  })
}

pub fn on_progress_skips_failed_and_drained_tasks_test() {
  let log = new_log()

  promise_pool.new(3)
  |> promise_pool.on_progress(from: Nil, with: fn(_, index, _) {
    record(log, "progress " <> int.to_string(index))
  })
  |> promise_pool.dispatch(from: 0, next: count_to(10), with: fn(item) {
    let delay = case item {
      0 -> 1
      1 -> 3
      _ -> 10
    }
    use _ <- promise.map(promise.wait(delay))
    record(log, "end " <> int.to_string(item))
    case item {
      1 -> Error("boom 1")
      _ -> Ok(item)
    }
  })
  |> promise.map(fn(result) {
    assert Error("boom 1") == result
    assert ["end 0", "progress 0", "end 1", "end 2", "end 3"] == entries(log)
  })
}

pub fn start_timer_fires_test() {
  let #(fired, _) = promise_pool.start_timer(1)

  promise.map(fired, fn(value) {
    assert Nil == value
  })
}

pub fn start_timer_cancel_prevents_firing_test() {
  let #(fired, cancel) = promise_pool.start_timer(5)
  cancel()

  promise.race_list([
    promise.map(fired, fn(_) { "fired" }),
    promise.map(promise.wait(20), fn(_) { "waited" }),
  ])
  |> promise.map(fn(winner) {
    assert "waited" == winner
  })
}

type Log

@external(javascript, "./promise_pool_test_ffi.mjs", "newLog")
fn new_log() -> Log

@external(javascript, "./promise_pool_test_ffi.mjs", "record")
fn record(log: Log, entry: String) -> Nil

@external(javascript, "./promise_pool_test_ffi.mjs", "entries")
fn entries(log: Log) -> List(String)

@external(javascript, "./promise_pool_test_ffi.mjs", "rejected")
fn rejected(message: String) -> Promise(a)

@external(javascript, "./promise_pool_test_ffi.mjs", "messageOf")
fn message_of(reason: Dynamic) -> String

fn converted(reason: Dynamic) -> String {
  "rejected: " <> message_of(reason)
}

fn rejecting_first_task(log: Log) -> fn(Int) -> Promise(Result(Int, String)) {
  fn(item) {
    case item {
      0 -> promise.await(promise.wait(1), fn(_) { rejected("boom") })
      _ -> {
        use _ <- promise.map(promise.wait(5))
        record(log, "end " <> int.to_string(item))
        Ok(item)
      }
    }
  }
}

fn rejecting_next(
  log: Log,
) -> fn(Int) -> Promise(Result(Option(#(Int, Int)), String)) {
  fn(item) {
    record(log, "next " <> int.to_string(item))
    case item {
      2 -> rejected("no more")
      _ -> promise.resolve(Ok(Some(#(item, item + 1))))
    }
  }
}

fn count_to(
  limit: Int,
) -> fn(Int) -> Promise(Result(Option(#(Int, Int)), String)) {
  fn(item) {
    case item < limit {
      True -> promise.resolve(Ok(Some(#(item, item + 1))))
      False -> promise.resolve(Ok(None))
    }
  }
}

fn logged_count_to(
  log: Log,
  limit: Int,
) -> fn(Int) -> Promise(Result(Option(#(Int, Int)), String)) {
  let next = count_to(limit)

  fn(item) {
    record(log, "next " <> int.to_string(item))
    next(item)
  }
}

fn timed_task(
  log: Log,
  delay: fn(Int) -> Int,
) -> fn(Int) -> Promise(Result(Int, String)) {
  fn(item) {
    record(log, "start " <> int.to_string(item))
    use _ <- promise.map(promise.wait(delay(item)))
    record(log, "end " <> int.to_string(item))
    Ok(item)
  }
}

fn max_concurrency(log: List(String)) -> Int {
  let #(_, max) =
    list.fold(log, #(0, 0), fn(acc, entry) {
      let #(current, max) = acc
      case
        string.starts_with(entry, "start "),
        string.starts_with(entry, "end ")
      {
        True, _ -> #(current + 1, int.max(max, current + 1))
        _, True -> #(current - 1, max)
        _, _ -> acc
      }
    })

  max
}

// The most tasks running at any call to `next`.
fn max_running_at_next(log: List(String)) -> Int {
  let #(_, max) =
    list.fold(log, #(0, 0), fn(acc, entry) {
      let #(current, max) = acc
      case
        string.starts_with(entry, "start "),
        string.starts_with(entry, "end "),
        string.starts_with(entry, "next ")
      {
        True, _, _ -> #(current + 1, max)
        _, True, _ -> #(current - 1, max)
        _, _, True -> #(current, int.max(max, current))
        _, _, _ -> acc
      }
    })

  max
}

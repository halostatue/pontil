# `pontil` Roadmap

Planned work that nothing needs yet.

## `pontil/promise_pool`

### Per-Task Timeout

`progress_timeout` fails the pool when no task finishes for a while. It does
not notice one hung task while others keep finishing; that task is only caught
once the rest have finished.

A per-task timeout would catch it within its own deadline. It belongs outside
the pool, as a combinator the caller applies in `with`:

```gleam
with: fn(item) {
  promise_pool.timeout(put_block(item), after: 60_000, error: BlockTimedOut)
}
```

It would reuse `Timer` and `start_timer`. A per-task timeout of T also limits
the gap between completions to T, so combining it with `progress_timeout` only
helps when the progress timeout is shorter.

A timeout on one promise has nothing to do with pools, so if `pontil` gains a
general promise module, the combinator goes there instead.

Neither timeout can stop the work it gives up on: there is no abort, so the
timed-out promise keeps running in the background.

### Constant Cost per Completion

Each time the pool waits, it calls `promise.race_list` over every running
task. `Promise.race` attaches a handler to each input on every call, so each
completion costs `O(limit)`, and a long-running task gathers one handler for
every completion that happens while it runs. This is negligible at the limits
in use (2× the CPU count, or the upload cap of 300) and only matters with
thousands of tasks.

The fix is a completion queue: each task pushes its result into a shared queue
when it settles, and the pool waits on the queue rather than racing every
task. That costs `O(1)` per completion with no handler build-up. It needs a
mutable queue, so a few more lines in `promise_pool_ffi.mjs`.

### Slow Asynchronous `next`

The tests use a `next` that resolves at once or after 1 ms. Add a test where
`next` takes much longer than the tasks while the pool is full, to check slot
accounting and progress-timeout behaviour while the pool waits on the
producer.

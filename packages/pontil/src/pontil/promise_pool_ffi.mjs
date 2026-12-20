// Timer FFI for `pontil/promise_pool`.
//
// The timer is deliberately kept referenced. The pool cancels every timer it starts once
// a task wins the race, so a live timer means a task is still pending; keeping the
// process alive lets the progress timeout fire instead of the process exiting silently
// while a hung task holds no handle on the event loop.
export function startTimer(milliseconds) {
  let id;

  const fired = new Promise((resolve) => {
    id = setTimeout(() => resolve(undefined), milliseconds);
  });

  return [fired, () => clearTimeout(id)];
}

// `gleam_javascript` has no way to create a rejected promise; the pool uses this to
// re-reject with the original reason after draining.
export function reject(reason) {
  return Promise.reject(reason);
}

// A mutable event log for the promise pool tests, so that tasks running
// inside the pool can report what they did and when.
import { toList } from "../gleam.mjs";

export function newLog() {
  return [];
}

export function record(log, entry) {
  log.push(entry);
}

export function entries(log) {
  return toList([...log]);
}

export function rejected(message) {
  return Promise.reject(new Error(message));
}

export function messageOf(reason) {
  return reason instanceof Error ? reason.message : String(reason);
}

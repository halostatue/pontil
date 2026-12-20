pub fn main() -> Nil {
  log("fixture pre ran")
}

@external(javascript, "./fixture_action_ffi.mjs", "log")
fn log(message: String) -> Nil

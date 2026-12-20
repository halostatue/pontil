pub fn main() -> Nil {
  log("fixture main ran")
}

@external(javascript, "./fixture_action_ffi.mjs", "log")
fn log(message: String) -> Nil

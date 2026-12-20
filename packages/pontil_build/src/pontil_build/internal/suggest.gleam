//// "Did you mean" matching for configuration keys, target names, and
//// commands.

import edit_distance
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Returns the candidate closest to `word` when the edit distance is at
/// most half the candidate's length. Ties go to the earlier candidate. Callers
/// check for exact matches first.
pub fn closest(word: String, among candidates: List(String)) -> Option(String) {
  candidates
  |> list.fold(None, fn(best, candidate) {
    let distance = edit_distance.levenshtein(word, candidate)
    let within = distance <= string.length(candidate) / 2

    case within, best {
      False, _ -> best
      True, None -> Some(#(candidate, distance))
      True, Some(#(_, best_distance)) if distance < best_distance ->
        Some(#(candidate, distance))
      True, Some(_) -> best
    }
  })
  |> option.map(fn(best) { best.0 })
}

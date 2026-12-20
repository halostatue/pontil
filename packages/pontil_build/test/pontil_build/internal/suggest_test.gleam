import gleam/option.{None, Some}
import pontil_build/internal/check
import pontil_build/internal/suggest

pub fn closest_within_half_length_test() {
  assert Some("raw") == suggest.closest("raws", check.legacy_keys)
  assert Some("raw") == suggest.closest("rw", check.legacy_keys)
  assert Some("entry") == suggest.closest("entyr", check.legacy_keys)
  assert Some("outfile") == suggest.closest("outfle", check.legacy_keys)
}

pub fn closest_prefers_nearest_test() {
  assert Some("outdir") == suggest.closest("outdirs", check.legacy_keys)
}

pub fn closest_none_when_too_far_test() {
  assert None == suggest.closest("xyz", check.legacy_keys)
  assert None == suggest.closest("deploy", ["main", "pre", "post"])
}

pub fn closest_targets_test() {
  assert Some("main") == suggest.closest("mian", ["main", "pre", "post"])
  assert Some("post") == suggest.closest("pots", ["main", "pre", "post"])
}

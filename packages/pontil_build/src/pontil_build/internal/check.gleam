//// Collecting validation for `[tools.pontil_build]`.
////
//// `document` walks the raw TOML document, not the parsed configuration,
//// because parsing drops unknown keys. It reports every problem it finds so
//// that one run shows all of them.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import pontil_build/error.{
  type BuildError, type ConfigIssue, type KeyLevel, ProjectLevel, TargetLevel,
}
import pontil_build/internal/suggest
import tom.{type Toml}

/// Target names in hook order.
pub const target_names = ["pre", "main", "post"]

/// The table path for project-level settings.
pub const project_table = "tools.pontil_build"

/// The keys accepted in the pontil_build v1 `[tools.pontil_build.bundle]`
/// table.
pub const legacy_keys = [
  "entry", "outdir", "outfile", "autoinstall", "esbuild_version", "minify",
  "analyze", "legal_comments", "raw",
]

/// Validates `[tools.pontil_build]` in a parsed `gleam.toml`.
///
/// Returns `MigrationRequired` when the bundle table uses the v1 layout, and
/// `ConfigInvalid` with every problem found otherwise.
pub fn document(
  doc: Dict(String, Toml),
  project_name: String,
) -> Result(Nil, BuildError) {
  case tom.get(doc, ["tools", "pontil_build"]) {
    Error(tom.NotFound(_)) -> Ok(Nil)
    Ok(tom.Table(table)) | Ok(tom.InlineTable(table)) ->
      project(table, project_name)
    _ ->
      Error(error.ConfigInvalid([error.InvalidValue("tools", "pontil_build")]))
  }
}

/// The default `entry` for a target.
pub fn default_entry(project_name: String, target: String) -> String {
  case target {
    "main" -> project_name <> ".gleam"
    _ -> project_name <> "_" <> target <> ".gleam"
  }
}

/// The default `outfile` for a target.
pub fn default_outfile(project_name: String, target: String) -> String {
  case target {
    "main" -> project_name <> ".cjs"
    _ -> project_name <> "." <> target <> ".cjs"
  }
}

/// The table path for a target.
pub fn target_table(target: String) -> String {
  project_table <> ".bundle." <> target
}

/// Whether a TOML value is a table (block or inline).
pub fn is_table(value: Toml) -> Bool {
  case value {
    tom.Table(_) | tom.InlineTable(_) -> True
    _ -> False
  }
}

fn project(
  table: Dict(String, Toml),
  project_name: String,
) -> Result(Nil, BuildError) {
  use bundle <- result.try(bundle_tables(table))

  let project_issues =
    table
    |> sorted_entries
    |> list.filter(fn(entry) { entry.0 != "bundle" })
    |> list.flat_map(fn(entry) {
      check_key(project_table, ProjectLevel, entry.0, entry.1)
    })

  let target_issues =
    list.flat_map(target_names, fn(name) {
      case dict.get(bundle.targets, name) {
        Ok(target) -> check_target(name, target)
        Error(Nil) -> []
      }
    })

  let duplicate_issues = duplicates(bundle.targets, project_name)

  case
    list.flatten([
      project_issues,
      bundle.issues,
      target_issues,
      duplicate_issues,
    ])
  {
    [] -> Ok(Nil)
    issues -> Error(error.ConfigInvalid(issues))
  }
}

type Bundle {
  Bundle(targets: Dict(String, Dict(String, Toml)), issues: List(ConfigIssue))
}

fn bundle_tables(table: Dict(String, Toml)) -> Result(Bundle, BuildError) {
  case dict.get(table, "bundle") {
    Error(Nil) -> Ok(Bundle(targets: dict.new(), issues: []))
    Ok(tom.Table(bundle)) | Ok(tom.InlineTable(bundle)) ->
      classify_bundle(bundle)
    Ok(_) ->
      Ok(
        Bundle(targets: dict.new(), issues: [
          error.InvalidValue(project_table, "bundle"),
        ]),
      )
  }
}

fn classify_bundle(bundle: Dict(String, Toml)) -> Result(Bundle, BuildError) {
  let #(tables, values) =
    bundle
    |> sorted_entries
    |> list.partition(fn(entry) { is_table(entry.1) })

  use <- bool.guard(
    tables == [] && values != [],
    return: Error(error.MigrationRequired),
  )

  let value_issues =
    list.map(values, fn(entry) { error.UnexpectedBundleValue(entry.0) })

  let #(known, unknown) =
    list.partition(tables, fn(entry) { list.contains(target_names, entry.0) })

  let target_issues =
    list.map(unknown, fn(entry) {
      error.UnknownTarget(entry.0, suggest.closest(entry.0, target_names))
    })

  let targets =
    known
    |> list.filter_map(fn(entry) {
      case entry.1 {
        tom.Table(target) | tom.InlineTable(target) -> Ok(#(entry.0, target))
        _ -> Error(Nil)
      }
    })
    |> dict.from_list

  Ok(Bundle(targets:, issues: list.append(value_issues, target_issues)))
}

fn check_target(name: String, target: Dict(String, Toml)) -> List(ConfigIssue) {
  let table = target_table(name)

  let key_issues =
    target
    |> sorted_entries
    |> list.flat_map(fn(entry) {
      check_key(table, TargetLevel, entry.0, entry.1)
    })

  let entry_issues = case dict.get(target, "entry") {
    Ok(tom.String(entry)) if entry != "" ->
      case is_valid_entry(entry) {
        True -> []
        False -> [error.InvalidEntry(name, entry)]
      }
    _ -> []
  }

  let outfile_issues = case dict.get(target, "outfile") {
    Ok(tom.String(outfile)) if outfile != "" ->
      case is_valid_outfile(outfile) {
        True -> []
        False -> [error.InvalidOutfile(name, outfile)]
      }
    _ -> []
  }

  list.flatten([key_issues, entry_issues, outfile_issues])
}

fn check_key(
  table: String,
  level: KeyLevel,
  key: String,
  value: Toml,
) -> List(ConfigIssue) {
  case known_key_levels(key) {
    [] -> [error.UnknownKey(table, key, suggestion(key, level))]
    levels ->
      case list.contains(levels, level), levels {
        True, _ ->
          case is_valid_value(key, value) {
            True -> []
            False -> [error.InvalidValue(table, key)]
          }
        False, [other, ..] -> [error.MisplacedKey(table, key, other)]
        False, [] -> []
      }
  }
}

fn suggestion(key: String, level: KeyLevel) -> Option(error.Suggestion) {
  use candidate <- option.map(suggest.closest(key, known_keys))

  case known_key_levels(candidate) {
    [other] if other != level -> error.SuggestKeyAt(candidate, other)
    _ -> error.SuggestKey(candidate)
  }
}

const known_keys = [
  "esbuild_version", "autoinstall", "outdir", "legal_comments", "minify",
  "analyze", "bundle", "entry", "outfile", "raw",
]

fn known_key_levels(key: String) -> List(KeyLevel) {
  case key {
    "esbuild_version"
    | "autoinstall"
    | "outdir"
    | "legal_comments"
    | "bundle" -> [
      ProjectLevel,
    ]
    "minify" | "analyze" -> [ProjectLevel, TargetLevel]
    "entry" | "outfile" | "raw" -> [TargetLevel]
    _ -> []
  }
}

fn is_valid_value(key: String, value: Toml) -> Bool {
  case key, value {
    "autoinstall", tom.Bool(_) -> True
    "legal_comments", tom.String(value) ->
      list.contains(["none", "inline", "eof", "linked", "external"], value)
    "minify", tom.Bool(_) -> True
    "minify", tom.Array(values) ->
      list.all(values, fn(value) {
        case value {
          tom.String("whitespace")
          | tom.String("syntax")
          | tom.String("identifiers") -> True
          _ -> False
        }
      })
    "analyze", tom.Bool(_) | "analyze", tom.String("verbose") -> True
    "raw", tom.Array(values) ->
      list.all(values, fn(value) {
        case value {
          tom.String(_) -> True
          _ -> False
        }
      })
    "esbuild_version", tom.String(value)
    | "outdir", tom.String(value)
    | "entry", tom.String(value)
    | "outfile", tom.String(value)
    -> value != ""
    _, _ -> False
  }
}

fn is_valid_entry(entry: String) -> Bool {
  use <- bool.guard(string.contains(entry, "\\"), return: False)
  use <- bool.guard(string.starts_with(entry, "/"), return: False)
  use <- bool.guard(!string.ends_with(entry, ".gleam"), return: False)

  let segments = string.split(entry, "/")

  list.all(segments, fn(segment) {
    segment != "" && segment != "." && segment != ".." && segment != ".gleam"
  })
  && !string.contains(entry, ":")
}

fn is_valid_outfile(outfile: String) -> Bool {
  !string.contains(outfile, "/")
  && !string.contains(outfile, "\\")
  && !string.contains(outfile, ":")
  && outfile != "."
  && outfile != ".."
}

fn duplicates(
  targets: Dict(String, Dict(String, Toml)),
  project_name: String,
) -> List(ConfigIssue) {
  // `main` is always built, so it takes part even when not configured.
  let effective =
    list.filter(target_names, fn(name) {
      name == "main" || dict.has_key(targets, name)
    })

  let value = fn(name, key, default) {
    case dict.get(targets, name) |> result.try(dict.get(_, key)) {
      Ok(tom.String(value)) -> value
      _ -> default
    }
  }

  let entries =
    list.map(effective, fn(name) {
      #(value(name, "entry", default_entry(project_name, name)), name)
    })

  let outfiles =
    list.map(effective, fn(name) {
      #(value(name, "outfile", default_outfile(project_name, name)), name)
    })

  list.append(
    repeated(entries)
      |> list.map(fn(dup) { error.DuplicateEntry(dup.0, dup.1) }),
    repeated(outfiles)
      |> list.map(fn(dup) { error.DuplicateOutfile(dup.0, dup.1) }),
  )
}

fn repeated(pairs: List(#(String, String))) -> List(#(String, List(String))) {
  pairs
  |> list.map(fn(pair) { pair.0 })
  |> list.unique
  |> list.filter_map(fn(value) {
    let names =
      list.filter_map(pairs, fn(pair) {
        case pair.0 == value {
          True -> Ok(pair.1)
          False -> Error(Nil)
        }
      })

    case names {
      [_, _, ..] -> Ok(#(value, names))
      _ -> Error(Nil)
    }
  })
}

fn sorted_entries(table: Dict(String, a)) -> List(#(String, a)) {
  table
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
}

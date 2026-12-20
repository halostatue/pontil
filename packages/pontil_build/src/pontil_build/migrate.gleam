//// Rewrites pontil_build v1 configuration in the v2 layout.
////
//// v1 kept every setting in `[tools.pontil_build.bundle]`. v2 moves `entry`,
//// `outfile`, and `raw` to `[tools.pontil_build.bundle.main]` and everything
//// else to `[tools.pontil_build]`. Keys that `migrate` does not recognize move
//// to `[tools.pontil_build]` and are reported by the next build or check.
//// Comments and the rest of `gleam.toml` are preserved.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import molt
import molt/cst
import molt/error as molt_error
import molt/ops
import molt/types
import pontil_build/error.{type BuildError}
import pontil_build/internal/check
import pontil_build/internal/suggest
import tom

/// The result of a migration.
pub type Migration {
  /// The configuration does not use the v1 layout.
  Unchanged
  /// The rewritten `gleam.toml` content.
  Migrated(content: String)
}

/// Migrate `gleam.toml` content from the v1 layout.
///
/// Migration fails without changes when the bundle table mixes v1 values with
/// target tables, or when an unknown key is closest to `entry`, `outfile`, or
/// `raw`: moving a misspelled target key to the project level would put it at
/// the wrong level.
pub fn migrate(content: String) -> Result(Migration, BuildError) {
  use doc <- result.try(
    tom.parse(content)
    |> result.map_error(error.ConfigParseError),
  )

  case tom.get(doc, ["tools", "pontil_build", "bundle"]) {
    Ok(tom.Table(bundle)) | Ok(tom.InlineTable(bundle)) -> {
      let #(tables, values) =
        bundle
        |> dict.to_list
        |> list.partition(fn(entry) { check.is_table(entry.1) })

      case tables, values {
        _, [] -> Ok(Unchanged)
        [], _ -> rewrite(content)
        _, _ ->
          values
          |> list.map(fn(entry) { entry.0 })
          |> list.sort(string.compare)
          |> list.map(error.UnexpectedBundleValue)
          |> error.ConfigInvalid
          |> Error
      }
    }
    Ok(_) ->
      Error(
        error.ConfigInvalid([error.InvalidValue(check.project_table, "bundle")]),
      )
    Error(tom.NotFound(_)) -> Ok(Unchanged)
    Error(tom.WrongType(..)) ->
      Error(error.ConfigInvalid([error.InvalidValue("tools", "pontil_build")]))
  }
}

const bundle_path = "tools.pontil_build.bundle"

const main_keys = ["entry", "outfile", "raw"]

fn rewrite(content: String) -> Result(Migration, BuildError) {
  use doc <- result.try(
    molt.parse(content) |> result.map_error(error.MigrationFailed),
  )
  use keys <- result.try(
    bundle_keys(doc) |> result.map_error(error.MigrationFailed),
  )

  case list.filter_map(keys, near_miss) {
    [] -> {
      let #(main, hoisted) =
        list.partition(keys, fn(key) { list.contains(main_keys, key) })

      move(doc, main:, hoisted:)
      |> result.map(fn(doc) { Migrated(molt.to_string(doc)) })
      |> result.map_error(error.MigrationFailed)
    }
    issues -> Error(error.MigrationHalted(issues))
  }
}

// `molt.keys` does not return keys in document order; the CST does, so moved
// keys keep their order. Fall back to `molt.keys` when the bundle is not
// a table node (for example, when it is written with dotted keys).
fn bundle_keys(
  doc: types.Document,
) -> Result(List(String), molt_error.MoltError) {
  use segments <- result.try(cst.parse_path(bundle_path))

  case cst.get(cst.from_document(doc), segments) {
    Ok(node) if node.kind == types.Table -> Ok(cst.list_keys(node))
    _ -> molt.keys(doc, bundle_path) |> result.map(list.sort(_, string.compare))
  }
}

fn near_miss(key: String) -> Result(error.ConfigIssue, Nil) {
  use <- bool.guard(list.contains(check.legacy_keys, key), return: Error(Nil))

  case suggest.closest(key, check.legacy_keys) {
    Some(candidate) ->
      case list.contains(main_keys, candidate) {
        True ->
          Ok(error.UnknownKey(
            bundle_path,
            key,
            Some(error.SuggestKey(candidate)),
          ))
        False -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

fn move(
  doc: types.Document,
  main main: List(String),
  hoisted hoisted: List(String),
) -> Result(types.Document, molt_error.MoltError) {
  // Moving the project keys first places `[tools.pontil_build]` before the
  // bundle table. `bundle.main` is created after the bundle table and takes its
  // comments, and then the emptied bundle table is removed; removing it keeps
  // its child tables.
  use doc <- result.try(case hoisted {
    [] -> Ok(doc)
    _ ->
      molt.move_keys(
        doc,
        from: bundle_path,
        to: check.project_table,
        keys: hoisted,
        on_conflict: ops.OnConflictError,
      )
  })

  let main_path = bundle_path <> ".main"

  use doc <- result.try(molt.move_keys(
    doc,
    from: bundle_path,
    to: main_path,
    keys: main,
    on_conflict: ops.OnConflictError,
  ))
  use doc <- result.try(molt.ensure_exists(doc, main_path, types.Table))
  use doc <- result.try(molt.move_comments(
    doc,
    from: bundle_path,
    to: main_path,
  ))
  molt.remove(doc, bundle_path)
}

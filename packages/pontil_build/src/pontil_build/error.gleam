//// Unified error type for `pontil_build` operations.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import molt/error as molt_error
import simplifile
import tom

/// Errors that can occur during build operations.
pub type BuildError {
  // Config errors
  ConfigFileError(path: String, error: simplifile.FileError)
  ConfigParseError(tom.ParseError)
  ConfigMissingName
  /// The configuration has one or more problems. Every problem found is listed.
  ConfigInvalid(issues: List(ConfigIssue))
  /// The configuration uses the v1 layout and must be migrated with `gleam run
  /// -m pontil_build migrate`.
  MigrationRequired

  // Migration errors
  /// Migration stopped before writing because some keys look like misspelled
  /// target keys (`entry`, `outfile`, or `raw`).
  MigrationHalted(issues: List(ConfigIssue))
  MigrationFailed(error: molt_error.MoltError)
  ConfigWriteError(path: String, error: simplifile.FileError)

  // Command errors
  UnknownCommand(command: String, suggestion: Option(String))
  UnexpectedArgument(command: String, argument: String)

  // Esbuild errors
  UnsupportedPlatform(os: String, arch: String)
  DownloadFailed(reason: String)
  ExtractionFailed(reason: String)
  EsbuildNotInstalled
  EsbuildVersionMismatch(installed: String, expected: String)
  /// esbuild failed for the named targets. Their output has already been
  /// printed.
  EsbuildFailed(targets: List(String))
  WrapperWriteFailed(path: String, error: simplifile.FileError)
  OutputDirFailed(path: String, error: simplifile.FileError)
  /// esbuild succeeded but did not create a target's output file.
  OutputMissing(path: String)
}

/// A single configuration problem.
pub type ConfigIssue {
  /// `key` in `table` is not a known key.
  UnknownKey(table: String, key: String, suggestion: Option(Suggestion))
  /// `key` in `table` is a known key that belongs at another level.
  MisplacedKey(table: String, key: String, level: KeyLevel)
  /// A table under `[tools.pontil_build.bundle]` is not `main`, `pre`, or
  /// `post`.
  UnknownTarget(name: String, suggestion: Option(String))
  /// A non-table value under `[tools.pontil_build.bundle]` next to target
  /// tables.
  UnexpectedBundleValue(key: String)
  /// `key` in `table` has the wrong type or an unsupported value.
  InvalidValue(table: String, key: String)
  /// A target `entry` is not a `.gleam` path inside `src/`.
  InvalidEntry(target: String, entry: String)
  /// A target `outfile` is not a plain filename.
  InvalidOutfile(target: String, outfile: String)
  /// More than one target uses the same `entry`.
  DuplicateEntry(entry: String, targets: List(String))
  /// More than one target uses the same `outfile`.
  DuplicateOutfile(outfile: String, targets: List(String))
  /// A target's `entry` file does not exist in `src/`.
  MissingEntry(target: String, path: String)
}

/// The configuration level a key belongs to.
pub type KeyLevel {
  /// `[tools.pontil_build]`
  ProjectLevel
  /// `[tools.pontil_build.bundle.main]`, `.pre`, or `.post`
  TargetLevel
}

/// A known key that is close to an unknown key.
pub type Suggestion {
  /// The suggested key is valid where the unknown key was found.
  SuggestKey(key: String)
  /// The suggested key belongs at another level.
  SuggestKeyAt(key: String, level: KeyLevel)
}

/// Format a BuildError as a human-readable string.
pub fn describe_error(error: BuildError) -> String {
  case error {
    ConfigFileError(path:, error:) ->
      "Could not read " <> path <> ": " <> simplifile.describe_error(error)
    ConfigParseError(_) -> "Failed to parse gleam.toml"
    ConfigMissingName -> "gleam.toml is missing the 'name' field"
    ConfigInvalid(issues:) ->
      "Invalid pontil_build configuration:" <> describe_issues(issues)
    MigrationRequired ->
      "[tools.pontil_build.bundle] uses the pontil_build v1 layout. Run: gleam run -m pontil_build migrate"
    MigrationHalted(issues:) ->
      "Migration stopped; gleam.toml was not changed. Fix these keys and run migrate again:"
      <> describe_issues(issues)
    MigrationFailed(error:) ->
      "Could not rewrite gleam.toml: " <> molt_error.describe_error(error)
    ConfigWriteError(path:, error:) ->
      "Could not write " <> path <> ": " <> simplifile.describe_error(error)
    UnknownCommand(command:, suggestion: Some(suggestion)) ->
      "Unknown command `"
      <> command
      <> "`; did you mean `"
      <> suggestion
      <> "`? Run: gleam run -m pontil_build help"
    UnknownCommand(command:, suggestion: None) ->
      "Unknown command `" <> command <> "`. Run: gleam run -m pontil_build help"
    UnexpectedArgument(command:, argument:) ->
      "Unexpected argument `" <> argument <> "` for `" <> command <> "`"
    UnsupportedPlatform(os, arch) ->
      "No esbuild binary available for " <> os <> "-" <> arch
    DownloadFailed(reason) -> "Failed to download esbuild: " <> reason
    ExtractionFailed(reason) -> "Failed to extract esbuild: " <> reason
    EsbuildNotInstalled ->
      "esbuild is not installed. Set autoinstall = true in [tools.pontil_build] or run: gleam run -m pontil_build install"
    EsbuildVersionMismatch(installed:, expected:) ->
      "esbuild "
      <> installed
      <> " is installed, but "
      <> expected
      <> " is configured. Set autoinstall = true in [tools.pontil_build] or run: gleam run -m pontil_build install"
    EsbuildFailed(targets:) ->
      "esbuild failed for " <> string.join(targets, ", ")
    WrapperWriteFailed(path:, error:) ->
      "Could not write entry wrapper "
      <> path
      <> ": "
      <> simplifile.describe_error(error)
    OutputDirFailed(path:, error:) ->
      "Could not create " <> path <> ": " <> simplifile.describe_error(error)
    OutputMissing(path:) -> "esbuild did not create " <> path
  }
}

/// Format a ConfigIssue as a human-readable string.
pub fn describe_issue(issue: ConfigIssue) -> String {
  case issue {
    UnknownKey(table:, key:, suggestion: None) ->
      "[" <> table <> "] unknown key `" <> key <> "`"
    UnknownKey(table:, key:, suggestion: Some(SuggestKey(suggestion))) ->
      "["
      <> table
      <> "] unknown key `"
      <> key
      <> "`; did you mean `"
      <> suggestion
      <> "`?"
    UnknownKey(table:, key:, suggestion: Some(SuggestKeyAt(suggestion, level))) ->
      "["
      <> table
      <> "] unknown key `"
      <> key
      <> "`; did you mean `"
      <> suggestion
      <> "`? It belongs in "
      <> describe_level(level)
    MisplacedKey(table:, key:, level:) ->
      "[" <> table <> "] `" <> key <> "` belongs in " <> describe_level(level)
    UnknownTarget(name:, suggestion: None) ->
      "[tools.pontil_build.bundle."
      <> name
      <> "] unknown target; targets are main, pre, and post"
    UnknownTarget(name:, suggestion: Some(suggestion)) ->
      "[tools.pontil_build.bundle."
      <> name
      <> "] unknown target; did you mean `"
      <> suggestion
      <> "`?"
    UnexpectedBundleValue(key:) ->
      "[tools.pontil_build.bundle] `"
      <> key
      <> "` is not a target table; target settings belong in [tools.pontil_build.bundle.main], .pre, or .post"
    InvalidValue(table:, key:) ->
      "[" <> table <> "] `" <> key <> "` must be " <> describe_expected(key)
    InvalidEntry(target:, entry:) ->
      "[tools.pontil_build.bundle."
      <> target
      <> "] entry `"
      <> entry
      <> "` must be a relative .gleam path inside src/ without empty, `.`, or `..` segments"
    InvalidOutfile(target:, outfile:) ->
      "[tools.pontil_build.bundle."
      <> target
      <> "] outfile `"
      <> outfile
      <> "` must be a filename without a directory"
    DuplicateEntry(entry:, targets:) ->
      "entry `" <> entry <> "` is used by " <> string.join(targets, ", ")
    DuplicateOutfile(outfile:, targets:) ->
      "outfile `" <> outfile <> "` is used by " <> string.join(targets, ", ")
    MissingEntry(target:, path:) ->
      "[tools.pontil_build.bundle."
      <> target
      <> "] entry file "
      <> path
      <> " does not exist"
  }
}

fn describe_issues(issues: List(ConfigIssue)) -> String {
  issues
  |> list.map(fn(issue) { "\n  - " <> describe_issue(issue) })
  |> string.concat
}

fn describe_level(level: KeyLevel) -> String {
  case level {
    ProjectLevel -> "[tools.pontil_build]"
    TargetLevel ->
      "a target table ([tools.pontil_build.bundle.main], .pre, or .post)"
  }
}

fn describe_expected(key: String) -> String {
  case key {
    "autoinstall" -> "true or false"
    "minify" ->
      "true, false, or an array of \"whitespace\", \"syntax\", and \"identifiers\""
    "analyze" -> "true, false, or \"verbose\""
    "legal_comments" ->
      "one of \"none\", \"inline\", \"eof\", \"linked\", or \"external\""
    "raw" -> "an array of strings"
    "bundle" -> "a table"
    "pontil_build" -> "a table"
    _ -> "a non-empty string"
  }
}

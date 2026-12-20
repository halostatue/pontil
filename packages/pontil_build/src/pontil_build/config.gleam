//// Configuration for `pontil_build`, parsed from `gleam.toml`.
////
//// Project-level settings live under `[tools.pontil_build]`. Each GitHub
//// Actions life-cycle hook is a target table under
//// `[tools.pontil_build.bundle]`: `main`, `pre`, and `post`. `main` is always
//// built; without a `[tools.pontil_build.bundle.main]` table it uses the
//// defaults.

import filepath
import gleam/bool
import gleam/dict.{type Dict}
import gleam/io
import gleam/list
import gleam/result
import pontil_build/error.{type BuildError}
import pontil_build/internal/check
import simplifile
import tom.{type Toml}

/// The default esbuild version
pub const default_esbuild_version = "0.28.2"

/// Optional checks to run during configuration parsing.
pub type Check {
  /// Warn if `pontil_build` is in `[dependencies]` instead of `[dev_dependencies]`.
  CheckDependencyPlacement
}

/// Minification options for esbuild.
pub type Minify {
  /// Apply all minification (--minify)
  MinifyAll
  /// No minification
  MinifyNone
  /// Granular minification (--minify-whitespace, --minify-syntax,
  /// --minify-identifiers)
  MinifySelected(options: List(String))
}

/// Analysis output options.
pub type Analyze {
  /// No analysis output
  AnalyzeOff
  /// Basic analysis (--analyze)
  AnalyzeOn
  /// Verbose analysis (--analyze=verbose)
  AnalyzeVerbose
}

/// A GitHub Actions life-cycle hook (`runs.pre`, `runs.main`, or `runs.post`).
pub type Hook {
  Pre
  Main
  Post
}

/// Project configuration parsed from `gleam.toml`.
pub type Config {
  Config(
    /// Project name from gleam.toml `name` field.
    project_name: String,
    /// esbuild version to download. Default: "0.28.2"
    esbuild_version: String,
    /// Auto-download esbuild if missing. Default: True
    autoinstall: Bool,
    /// Output directory. Default: "dist"
    outdir: String,
    /// Legal comments handling. Default: "external"
    legal_comments: String,
    /// Targets in hook order (`pre`, `main`, `post`). `main` is always present.
    targets: List(Target),
  )
}

/// One bundle, built from one entry module.
pub type Target {
  Target(
    /// The life-cycle hook this target is for.
    hook: Hook,
    /// Entry Gleam file, relative to `src/`. Default: `{name}.gleam` for `main`
    /// and `{name}_{hook}.gleam` for `pre` and `post`.
    entry: String,
    /// Output filename, written to `outdir`. Default: `{name}.cjs` for `main`
    /// and `{name}.{hook}.cjs` for `pre` and `post`.
    outfile: String,
    /// Minification settings. Default: the project `minify` setting, or
    /// MinifyAll.
    minify: Minify,
    /// Analysis output. Default: the project `analyze` setting, or AnalyzeOff.
    analyze: Analyze,
    /// Extra raw esbuild flags. Default: []
    raw: List(String),
  )
}

/// Read and parse configuration from `gleam.toml` in the project `root`.
///
/// The read fails if any target's `entry` file does not exist in `src/`.
pub fn read(
  root root: String,
  checks checks: List(Check),
) -> Result(Config, BuildError) {
  let path = filepath.join(root, "gleam.toml")

  use content <- result.try(
    simplifile.read(path)
    |> result.map_error(error.ConfigFileError(path, _)),
  )
  use config <- result.try(parse(content:, checks:))

  let missing =
    list.filter_map(config.targets, fn(target) {
      let entry = filepath.join(filepath.join(root, "src"), target.entry)
      case simplifile.is_file(entry) {
        Ok(True) -> Error(Nil)
        _ ->
          Ok(error.MissingEntry(hook_name(target.hook), "src/" <> target.entry))
      }
    })

  case missing {
    [] -> Ok(config)
    issues -> Error(error.ConfigInvalid(issues))
  }
}

/// Parse configuration from a TOML string. Every configuration problem is
/// reported in one `ConfigInvalid` error.
pub fn parse(
  content content: String,
  checks checks: List(Check),
) -> Result(Config, BuildError) {
  use doc <- result.try(
    tom.parse(content)
    |> result.map_error(error.ConfigParseError),
  )

  run_checks(checks, doc)

  use name <- result.try(
    tom.get_string(doc, ["name"])
    |> result.replace_error(error.ConfigMissingName),
  )

  use Nil <- result.map(check.document(doc, name))

  let project =
    tom.get_table(doc, ["tools", "pontil_build"])
    |> result.unwrap(dict.new())

  let bundle =
    tom.get_table(project, ["bundle"])
    |> result.unwrap(dict.new())

  let minify = parse_minify(project, MinifyAll)
  let analyze = parse_analyze(project, AnalyzeOff)

  let targets =
    list.filter_map([Pre, Main, Post], fn(hook) {
      let table = tom.get_table(bundle, [hook_name(hook)])
      case hook {
        Main -> Ok(result.unwrap(table, dict.new()))
        Pre | Post -> result.replace_error(table, Nil)
      }
      |> result.map(target(_, hook, name, minify, analyze))
    })

  Config(
    project_name: name,
    esbuild_version: get_string(
      project,
      "esbuild_version",
      default_esbuild_version,
    ),
    autoinstall: tom.get_bool(project, ["autoinstall"]) |> result.unwrap(True),
    outdir: get_string(project, "outdir", "dist"),
    legal_comments: get_string(project, "legal_comments", "external"),
    targets:,
  )
}

/// The configuration name of a hook: `pre`, `main`, or `post`.
pub fn hook_name(hook: Hook) -> String {
  case hook {
    Pre -> "pre"
    Main -> "main"
    Post -> "post"
  }
}

/// Convert minify config to esbuild CLI flags.
pub fn minify_flags(minify: Minify) -> List(String) {
  case minify {
    MinifyAll -> ["--minify"]
    MinifyNone -> []
    MinifySelected(options) -> list.map(options, fn(opt) { "--minify-" <> opt })
  }
}

/// Convert analyze config to esbuild CLI flags.
pub fn analyze_flags(analyze: Analyze) -> List(String) {
  case analyze {
    AnalyzeOff -> []
    AnalyzeOn -> ["--analyze"]
    AnalyzeVerbose -> ["--analyze=verbose"]
  }
}

/// Convert `legal_comments` config to esbuild CLI flag.
pub fn legal_comments_flag(value: String) -> List(String) {
  case value {
    "eof" -> []
    _ -> ["--legal-comments=" <> value]
  }
}

fn target(
  table: Dict(String, Toml),
  hook: Hook,
  project_name: String,
  minify: Minify,
  analyze: Analyze,
) -> Target {
  let key = hook_name(hook)

  Target(
    hook:,
    entry: get_string(table, "entry", check.default_entry(project_name, key)),
    outfile: get_string(
      table,
      "outfile",
      check.default_outfile(project_name, key),
    ),
    minify: parse_minify(table, minify),
    analyze: parse_analyze(table, analyze),
    raw: tom.get_array(table, ["raw"])
      |> result.unwrap([])
      |> list.filter_map(tom.as_string),
  )
}

fn get_string(
  table: Dict(String, Toml),
  key: String,
  default: String,
) -> String {
  tom.get_string(table, [key]) |> result.unwrap(default)
}

fn parse_minify(table: Dict(String, Toml), default: Minify) -> Minify {
  case tom.get_bool(table, ["minify"]), tom.get_array(table, ["minify"]) {
    Ok(True), _ -> MinifyAll
    Ok(False), _ -> MinifyNone
    _, Ok(values) ->
      case list.filter_map(values, tom.as_string) {
        [] -> MinifyNone
        values -> MinifySelected(options: values)
      }
    _, _ -> default
  }
}

fn parse_analyze(table: Dict(String, Toml), default: Analyze) -> Analyze {
  case tom.get_bool(table, ["analyze"]), tom.get_string(table, ["analyze"]) {
    Ok(True), _ -> AnalyzeOn
    Ok(False), _ -> AnalyzeOff
    _, Ok("verbose") -> AnalyzeVerbose
    _, _ -> default
  }
}

fn run_checks(checks: List(Check), doc: Dict(String, Toml)) -> Nil {
  case list.unique(checks) {
    [] -> Nil
    [CheckDependencyPlacement, ..] -> check_dependency_placement(doc)
  }
}

fn check_dependency_placement(doc: Dict(String, Toml)) -> Nil {
  let deps =
    tom.get_table(doc, ["dependencies"])
    |> result.unwrap(or: dict.new())

  use <- bool.guard(
    bool.negate(dict.has_key(deps, "pontil_build")),
    return: Nil,
  )

  io.println_error(
    "Warning: pontil_build is listed in [dependencies] but should be in [dev_dependencies].
    Run: gleam remove pontil_build && gleam add --dev pontil_build
    ",
  )
}

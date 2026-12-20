import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pontil_build/config.{
  AnalyzeOff, AnalyzeOn, AnalyzeVerbose, Main, MinifyAll, MinifyNone,
  MinifySelected, Post, Pre, Target,
}
import pontil_build/error
import simplifile
import take

pub fn parse_defaults_test() {
  let toml = "name = \"my_action\"\nversion = \"1.0.0\"\n"

  let assert Ok(cfg) = config.parse(toml, [])

  assert "my_action" == cfg.project_name
  assert "dist" == cfg.outdir
  assert True == cfg.autoinstall
  assert "0.28.2" == cfg.esbuild_version
  assert "external" == cfg.legal_comments
  assert [
      Target(
        hook: Main,
        entry: "my_action.gleam",
        outfile: "my_action.cjs",
        minify: MinifyAll,
        analyze: AnalyzeOff,
        raw: [],
      ),
    ]
    == cfg.targets
}

pub fn parse_empty_bundle_test() {
  let toml = "name = \"my_action\"\n[tools.pontil_build.bundle]\n"

  let assert Ok(cfg) = config.parse(toml, [])
  let assert [Target(hook: Main, ..)] = cfg.targets
}

pub fn parse_project_settings_test() {
  let toml =
    "
name = \"my_action\"

[tools.pontil_build]
outdir = \"build/out\"
autoinstall = false
esbuild_version = \"0.27.0\"
legal_comments = \"none\"
minify = [\"syntax\"]
analyze = \"verbose\"
"

  let assert Ok(cfg) = config.parse(toml, [])

  assert "build/out" == cfg.outdir
  assert False == cfg.autoinstall
  assert "0.27.0" == cfg.esbuild_version
  assert "none" == cfg.legal_comments
  let assert [Target(minify:, analyze:, ..)] = cfg.targets
  assert MinifySelected(["syntax"]) == minify
  assert AnalyzeVerbose == analyze
}

pub fn parse_lifecycle_targets_test() {
  let toml =
    "
name = \"my_action\"

[tools.pontil_build]
minify = false
analyze = true

[tools.pontil_build.bundle.post]
entry = \"my_action/post.gleam\"
outfile = \"post.cjs\"
minify = true
raw = [\"--drop:debugger\"]

[tools.pontil_build.bundle.pre]
analyze = false

[tools.pontil_build.bundle.main]
outfile = \"main.cjs\"
"

  let assert Ok(cfg) = config.parse(toml, [])

  assert [
      Target(
        hook: Pre,
        entry: "my_action_pre.gleam",
        outfile: "my_action.pre.cjs",
        minify: MinifyNone,
        analyze: AnalyzeOff,
        raw: [],
      ),
      Target(
        hook: Main,
        entry: "my_action.gleam",
        outfile: "main.cjs",
        minify: MinifyNone,
        analyze: AnalyzeOn,
        raw: [],
      ),
      Target(
        hook: Post,
        entry: "my_action/post.gleam",
        outfile: "post.cjs",
        minify: MinifyAll,
        analyze: AnalyzeOn,
        raw: ["--drop:debugger"],
      ),
    ]
    == cfg.targets
}

pub fn parse_implicit_main_with_post_test() {
  let toml = "name = \"my_action\"\n[tools.pontil_build.bundle.post]\n"

  let assert Ok(cfg) = config.parse(toml, [])
  let assert [
    Target(hook: Main, entry: "my_action.gleam", outfile: "my_action.cjs", ..),
    Target(
      hook: Post,
      entry: "my_action_post.gleam",
      outfile: "my_action.post.cjs",
      ..,
    ),
  ] = cfg.targets
}

pub fn parse_minify_empty_array_test() {
  let toml = "name = \"my_action\"\n[tools.pontil_build]\nminify = []\n"

  let assert Ok(cfg) = config.parse(toml, [])
  let assert [Target(minify: MinifyNone, ..)] = cfg.targets
}

pub fn parse_inline_target_table_test() {
  let toml =
    "name = \"my_action\"\n[tools.pontil_build.bundle]\nmain = { outfile = \"index.cjs\" }\n"

  let assert Ok(cfg) = config.parse(toml, [])
  let assert [Target(hook: Main, outfile: "index.cjs", ..)] = cfg.targets
}

pub fn parse_missing_name_test() {
  let toml = "version = \"1.0.0\"\n"
  let assert Error(error.ConfigMissingName) = config.parse(toml, [])
}

pub fn parse_invalid_toml_test() {
  let toml = "this is not valid toml {{{"
  let assert Error(error.ConfigParseError(_)) = config.parse(toml, [])
}

pub fn v1_layout_requires_migration_test() {
  let toml =
    "name = \"my_action\"\n[tools.pontil_build.bundle]\nentry = \"x.gleam\"\nminfy = true\n"

  let assert Error(error.MigrationRequired) = config.parse(toml, [])
}

pub fn every_issue_reported_test() {
  let toml =
    "
name = \"my_action\"

[tools.pontil_build]
minfy = true
outfle = \"x.cjs\"
outfile = \"y.cjs\"
autoinstall = \"yes\"
legal_comments = \"extrnal\"
nothing_like_it = 1

[tools.pontil_build.bundle]
entry = \"stray.gleam\"

[tools.pontil_build.bundle.mian]

[tools.pontil_build.bundle.deploy]

[tools.pontil_build.bundle.post]
esbuild_version = \"0.28.2\"
analyze = \"verbos\"
minify = [\"whitespace\", \"bogus\"]
raw = [1]
entry = \"../post.gleam\"
outfile = \"out/post.cjs\"
"

  let assert Error(error.ConfigInvalid(issues)) = config.parse(toml, [])

  assert [
      error.InvalidValue("tools.pontil_build", "autoinstall"),
      error.InvalidValue("tools.pontil_build", "legal_comments"),
      error.UnknownKey(
        "tools.pontil_build",
        "minfy",
        Some(error.SuggestKey("minify")),
      ),
      error.UnknownKey("tools.pontil_build", "nothing_like_it", None),
      error.MisplacedKey("tools.pontil_build", "outfile", error.TargetLevel),
      error.UnknownKey(
        "tools.pontil_build",
        "outfle",
        Some(error.SuggestKeyAt("outfile", error.TargetLevel)),
      ),
      error.UnexpectedBundleValue("entry"),
      error.UnknownTarget("deploy", None),
      error.UnknownTarget("mian", Some("main")),
      error.InvalidValue("tools.pontil_build.bundle.post", "analyze"),
      error.MisplacedKey(
        "tools.pontil_build.bundle.post",
        "esbuild_version",
        error.ProjectLevel,
      ),
      error.InvalidValue("tools.pontil_build.bundle.post", "minify"),
      error.InvalidValue("tools.pontil_build.bundle.post", "raw"),
      error.InvalidEntry("post", "../post.gleam"),
      error.InvalidOutfile("post", "out/post.cjs"),
    ]
    == issues
}

pub fn invalid_entries_test() {
  let invalid = [
    "/abs/x.gleam", "../x.gleam", "a/../x.gleam", "./x.gleam", "a//x.gleam",
    "a\\x.gleam", "x.mjs", ".gleam", "C:/x.gleam", "x",
  ]

  invalid
  |> list.each(fn(entry) {
    let toml =
      "name = \"a\"\n[tools.pontil_build.bundle.main]\nentry = \""
      <> string.replace(entry, "\\", "\\\\")
      <> "\"\n"
    let assert Error(error.ConfigInvalid([error.InvalidEntry("main", got)])) =
      config.parse(toml, [])
    assert entry == got
  })
}

pub fn valid_nested_entry_test() {
  let toml =
    "name = \"a\"\n[tools.pontil_build.bundle.main]\nentry = \"a/b/c.gleam\"\n"
  let assert Ok(cfg) = config.parse(toml, [])
  let assert [Target(entry: "a/b/c.gleam", ..)] = cfg.targets
}

pub fn empty_string_values_test() {
  let toml =
    "name = \"a\"\n[tools.pontil_build]\noutdir = \"\"\n[tools.pontil_build.bundle.main]\nentry = \"\"\noutfile = \"\"\n"
  let assert Error(error.ConfigInvalid(issues)) = config.parse(toml, [])
  assert [
      error.InvalidValue("tools.pontil_build", "outdir"),
      error.InvalidValue("tools.pontil_build.bundle.main", "entry"),
      error.InvalidValue("tools.pontil_build.bundle.main", "outfile"),
    ]
    == issues
}

pub fn invalid_outfiles_test() {
  ["a/b.cjs", "a\\b.cjs", "..", ".", "c:b.cjs"]
  |> list.each(fn(outfile) {
    let toml =
      "name = \"a\"\n[tools.pontil_build.bundle.main]\noutfile = \""
      <> string.replace(outfile, "\\", "\\\\")
      <> "\"\n"
    let assert Error(error.ConfigInvalid([error.InvalidOutfile("main", got)])) =
      config.parse(toml, [])
    assert outfile == got
  })
}

pub fn duplicate_entry_and_outfile_test() {
  let toml =
    "
name = \"my_action\"

[tools.pontil_build.bundle.pre]
entry = \"my_action.gleam\"
outfile = \"same.cjs\"

[tools.pontil_build.bundle.post]
outfile = \"same.cjs\"
"

  let assert Error(error.ConfigInvalid(issues)) = config.parse(toml, [])
  assert [
      error.DuplicateEntry("my_action.gleam", ["pre", "main"]),
      error.DuplicateOutfile("same.cjs", ["pre", "post"]),
    ]
    == issues
}

pub fn wrong_shapes_test() {
  let assert Error(error.ConfigInvalid([
    error.InvalidValue("tools", "pontil_build"),
  ])) = config.parse("name = \"a\"\n[tools]\npontil_build = 1\n", [])

  let assert Error(error.ConfigInvalid([
    error.InvalidValue("tools.pontil_build", "bundle"),
  ])) = config.parse("name = \"a\"\n[tools.pontil_build]\nbundle = 1\n", [])

  let assert Error(error.ConfigInvalid([
    error.MisplacedKey(
      "tools.pontil_build.bundle.main",
      "bundle",
      error.ProjectLevel,
    ),
  ])) =
    config.parse(
      "name = \"a\"\n[tools.pontil_build.bundle.main]\nbundle = 1\n",
      [],
    )
}

pub fn read_checks_entry_files_test() {
  let root = "build/test-tmp/read-entries"
  let assert Ok(_) = reset(root)
  let assert Ok(_) = simplifile.create_directory_all(root <> "/src")
  let assert Ok(_) =
    simplifile.write(
      "name = \"my_action\"\n[tools.pontil_build.bundle.post]\n",
      to: root <> "/gleam.toml",
    )

  let assert Error(error.ConfigInvalid(issues)) =
    config.read(root: root, checks: [])
  assert [
      error.MissingEntry("main", "src/my_action.gleam"),
      error.MissingEntry("post", "src/my_action_post.gleam"),
    ]
    == issues

  let assert Ok(_) = simplifile.write("", to: root <> "/src/my_action.gleam")
  let assert Ok(_) =
    simplifile.write("", to: root <> "/src/my_action_post.gleam")
  let assert Ok(cfg) = config.read(root: root, checks: [])
  assert "my_action" == cfg.project_name
}

pub fn read_missing_file_test() {
  let assert Error(error.ConfigFileError("build/test-tmp/none/gleam.toml", _)) =
    config.read(root: "build/test-tmp/none", checks: [])
}

pub fn minify_flags_all_test() {
  assert ["--minify"] == config.minify_flags(MinifyAll)
}

pub fn minify_flags_none_test() {
  assert [] == config.minify_flags(MinifyNone)
}

pub fn minify_flags_selected_test() {
  assert ["--minify-whitespace", "--minify-identifiers"]
    == config.minify_flags(MinifySelected(["whitespace", "identifiers"]))
}

pub fn analyze_flags_test() {
  assert [] == config.analyze_flags(AnalyzeOff)
  assert ["--analyze"] == config.analyze_flags(AnalyzeOn)
  assert ["--analyze=verbose"] == config.analyze_flags(AnalyzeVerbose)
}

pub fn legal_comments_flag_test() {
  assert [] == config.legal_comments_flag("eof")
  assert ["--legal-comments=external"] == config.legal_comments_flag("external")
  assert ["--legal-comments=none"] == config.legal_comments_flag("none")
}

pub fn hook_name_test() {
  assert "pre" == config.hook_name(Pre)
  assert "main" == config.hook_name(Main)
  assert "post" == config.hook_name(Post)
}

pub fn parse_with_check_in_dependencies_warns_test() {
  let toml =
    "
name = \"my_action\"
[dependencies]
pontil_build = \">= 1.0.0\"
"
  let #(result, stderr) =
    take.with_stderr(fn() {
      config.parse(toml, [config.CheckDependencyPlacement])
    })
  let assert Ok(_) = result
  assert True == string.contains(stderr, "pontil_build")
  assert True == string.contains(stderr, "[dev_dependencies]")
}

pub fn parse_with_check_in_dev_dependencies_no_warning_test() {
  let toml =
    "
name = \"my_action\"
[dev_dependencies]
pontil_build = \">= 1.0.0\"
"
  let #(result, stderr) =
    take.with_stderr(fn() {
      config.parse(toml, [config.CheckDependencyPlacement])
    })
  let assert Ok(_) = result
  assert "" == stderr
}

pub fn parse_with_check_no_dependencies_no_warning_test() {
  let toml = "name = \"my_action\"\n"
  let #(result, stderr) =
    take.with_stderr(fn() {
      config.parse(toml, [config.CheckDependencyPlacement])
    })
  let assert Ok(_) = result
  assert "" == stderr
}

fn reset(path: String) -> Result(Nil, simplifile.FileError) {
  case simplifile.delete(path) {
    Ok(Nil) | Error(simplifile.Enoent) -> simplifile.create_directory_all(path)
    Error(e) -> Error(e)
  }
}

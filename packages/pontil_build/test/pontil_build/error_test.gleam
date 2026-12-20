import gleam/option.{None, Some}
import gleam/string
import pontil_build/error
import simplifile
import tom

pub fn describe_config_errors_test() {
  assert "Could not read gleam.toml: No such file or directory"
    == error.describe_error(error.ConfigFileError(
      "gleam.toml",
      simplifile.Enoent,
    ))
  assert "Failed to parse gleam.toml"
    == error.describe_error(
      error.ConfigParseError(tom.Unexpected(got: "x", expected: "y")),
    )
  assert "gleam.toml is missing the 'name' field"
    == error.describe_error(error.ConfigMissingName)
  assert True
    == string.contains(
      error.describe_error(error.MigrationRequired),
      "gleam run -m pontil_build migrate",
    )
}

pub fn describe_config_invalid_lists_issues_test() {
  assert "Invalid pontil_build configuration:
  - [tools.pontil_build] unknown key `minfy`; did you mean `minify`?
  - [tools.pontil_build.bundle.mian] unknown target; did you mean `main`?" == error.describe_error(
      error.ConfigInvalid([
        error.UnknownKey(
          "tools.pontil_build",
          "minfy",
          Some(error.SuggestKey("minify")),
        ),
        error.UnknownTarget("mian", Some("main")),
      ]),
    )
}

pub fn describe_migration_halted_test() {
  assert "Migration stopped; gleam.toml was not changed. Fix these keys and run migrate again:
  - [tools.pontil_build.bundle] unknown key `outfle`; did you mean `outfile`?"
    == error.describe_error(
      error.MigrationHalted([
        error.UnknownKey(
          "tools.pontil_build.bundle",
          "outfle",
          Some(error.SuggestKey("outfile")),
        ),
      ]),
    )
}

pub fn describe_issues_test() {
  assert "[tools.pontil_build] unknown key `x`"
    == error.describe_issue(error.UnknownKey("tools.pontil_build", "x", None))
  assert "[tools.pontil_build] unknown key `outfle`; did you mean `outfile`? It belongs in a target table ([tools.pontil_build.bundle.main], .pre, or .post)"
    == error.describe_issue(error.UnknownKey(
      "tools.pontil_build",
      "outfle",
      Some(error.SuggestKeyAt("outfile", error.TargetLevel)),
    ))
  assert "[tools.pontil_build.bundle.post] `esbuild_version` belongs in [tools.pontil_build]"
    == error.describe_issue(error.MisplacedKey(
      "tools.pontil_build.bundle.post",
      "esbuild_version",
      error.ProjectLevel,
    ))
  assert "[tools.pontil_build.bundle.deploy] unknown target; targets are main, pre, and post"
    == error.describe_issue(error.UnknownTarget("deploy", None))
  assert "[tools.pontil_build] `analyze` must be true, false, or \"verbose\""
    == error.describe_issue(error.InvalidValue("tools.pontil_build", "analyze"))
  assert "entry `a.gleam` is used by pre, main"
    == error.describe_issue(error.DuplicateEntry("a.gleam", ["pre", "main"]))
  assert "[tools.pontil_build.bundle.post] entry file src/a_post.gleam does not exist"
    == error.describe_issue(error.MissingEntry("post", "src/a_post.gleam"))
}

pub fn describe_command_errors_test() {
  assert "Unknown command `buld`; did you mean `build`? Run: gleam run -m pontil_build help"
    == error.describe_error(error.UnknownCommand("buld", Some("build")))
  assert "Unknown command `--minify`. Run: gleam run -m pontil_build help"
    == error.describe_error(error.UnknownCommand("--minify", None))
  assert "Unexpected argument `x` for `build`"
    == error.describe_error(error.UnexpectedArgument("build", "x"))
}

pub fn describe_esbuild_errors_test() {
  assert "No esbuild binary available for haiku-m68k"
    == error.describe_error(error.UnsupportedPlatform(os: "haiku", arch: "m68k"))
  assert True
    == string.contains(
      error.describe_error(error.EsbuildNotInstalled),
      "not installed",
    )
  assert True
    == string.contains(
      error.describe_error(error.EsbuildVersionMismatch("0.27.0", "0.28.2")),
      "esbuild 0.27.0 is installed, but 0.28.2 is configured",
    )
  assert "esbuild failed for pre, post"
    == error.describe_error(error.EsbuildFailed(["pre", "post"]))
  assert "esbuild did not create dist/a.cjs"
    == error.describe_error(error.OutputMissing("dist/a.cjs"))
}

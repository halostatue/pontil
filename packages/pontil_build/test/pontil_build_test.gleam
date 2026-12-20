import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import pontil_build
import pontil_build/config
import pontil_build/error
import pontil_build/esbuild
import shellout
import simplifile
import take

pub fn main() {
  gleeunit.main()
}

pub fn parse_command_test() {
  assert Ok(pontil_build.Build) == pontil_build.parse_command([])
  assert Ok(pontil_build.Build) == pontil_build.parse_command(["build"])
  assert Ok(pontil_build.Install) == pontil_build.parse_command(["install"])
  assert Ok(pontil_build.Check) == pontil_build.parse_command(["check"])
  assert Ok(pontil_build.Help) == pontil_build.parse_command(["help"])
  assert Ok(pontil_build.Help) == pontil_build.parse_command(["--help"])
  assert Ok(pontil_build.Migrate(dry_run: False))
    == pontil_build.parse_command(["migrate"])
  assert Ok(pontil_build.Migrate(dry_run: True))
    == pontil_build.parse_command(["migrate", "--dry-run"])
}

pub fn parse_command_errors_test() {
  assert Error(error.UnknownCommand("buld", Some("build")))
    == pontil_build.parse_command(["buld"])
  assert Error(error.UnknownCommand("--minify", None))
    == pontil_build.parse_command(["--minify"])
  assert Error(error.UnexpectedArgument("build", "extra"))
    == pontil_build.parse_command(["build", "extra"])
  assert Error(error.UnexpectedArgument("migrate", "--force"))
    == pontil_build.parse_command(["migrate", "--force"])
  assert Error(error.UnexpectedArgument("migrate", "extra"))
    == pontil_build.parse_command(["migrate", "--dry-run", "extra"])
  assert Error(error.UnexpectedArgument("--help", "x"))
    == pontil_build.parse_command(["--help", "x"])
}

pub fn run_help_test() {
  let #(result, stdout) = take.with_stdout(fn() { pontil_build.run(["help"]) })
  assert Ok(Nil) == result
  assert True == string.contains(stdout, "Usage: gleam run -m pontil_build")
  assert True == string.contains(stdout, "migrate --dry-run")
}

pub fn run_unknown_command_test() {
  assert Error(error.UnknownCommand("chekc", Some("check")))
    == pontil_build.run(["chekc"])
}

// These run against pontil_build's own gleam.toml, which has no
// pontil_build configuration.
pub fn run_check_test() {
  let #(result, stdout) = take.with_stdout(fn() { pontil_build.run(["check"]) })
  assert Ok(Nil) == result
  assert "Configuration is valid.\n" == stdout
}

pub fn run_migrate_dry_run_unchanged_test() {
  let #(result, stdout) =
    take.with_stdout(fn() { pontil_build.run(["migrate", "--dry-run"]) })
  assert Ok(Nil) == result
  assert "gleam.toml does not need migration.\n" == stdout
}

pub fn build_without_esbuild_test() {
  let assert Ok(cfg) =
    config.parse(
      "name = \"a\"\n[tools.pontil_build]\nautoinstall = false\n",
      [],
    )

  let settings =
    pontil_build.configure()
    |> pontil_build.project_root("build/test-tmp/no-project")
    |> pontil_build.esbuild_directory("build/test-tmp/no-esbuild")

  assert Error(error.EsbuildNotInstalled)
    == pontil_build.dispatch_build(settings, cfg)
}

// The tests below build `fixture_project` end to end. They need the
// `gleam` binary and download esbuild into build/dev/bin if the configured
// version is not already there.

pub fn fixture_project_builds_all_targets_test() {
  let root = fixture("all-targets")
  let #(result, stdout, _) = build_fixture(root)
  assert Ok(Nil) == result

  let assert Ok(main) = simplifile.read(root <> "/dist/fixture_action.cjs")
  let assert Ok(pre) = simplifile.read(root <> "/dist/fixture_action.pre.cjs")
  let assert Ok(post) = simplifile.read(root <> "/dist/post.cjs")
  assert True == string.contains(main, "fixture main ran")
  assert True == string.contains(pre, "fixture pre ran")
  assert True == string.contains(post, "fixture post ran")
  assert False == string.contains(main, "fixture pre ran")

  // Output is printed in hook order after all targets finish.
  let commands =
    stdout
    |> string.split("\n")
    |> list.filter(string.starts_with(_, "$ "))
    |> list.map(fn(line) {
      case string.split_once(line, "/gleam.") {
        Ok(#(_, rest)) -> string.slice(rest, 0, 4)
        Error(Nil) -> line
      }
    })
  assert ["pre.", "main", "post"] == commands
}

pub fn fixture_project_legal_comments_test() {
  let root = fixture("legal-comments")
  let #(result, _, _) = build_fixture(root)
  assert Ok(Nil) == result

  let assert Ok(legal) =
    simplifile.read(root <> "/dist/fixture_action.cjs.LEGAL.txt")
  assert True == string.contains(legal, "Fixture legal comment")

  // esbuild does not write a `.LEGAL.txt` file for a bundle without
  // legal comments, which is why the build does not require one.
  assert Ok(False) == simplifile.is_file(root <> "/dist/post.cjs.LEGAL.txt")
}

pub fn fixture_project_rebuild_has_no_stale_warning_test() {
  let root = fixture("rebuild")
  let #(first, _, _) = build_fixture(root)
  assert Ok(Nil) == first

  // Wait past the one-second `mtime` resolution so an output that esbuild
  // did not rewrite would look stale.
  process.sleep(1100)

  let #(second, _, stderr) = build(root)
  assert Ok(Nil) == second
  assert False == string.contains(stderr, "did not write")
}

pub fn fixture_project_stale_file_warning_test() {
  let root = fixture("stale")
  let assert Ok(_) = simplifile.create_directory_all(root <> "/dist")
  let assert Ok(_) = simplifile.write("old", to: root <> "/dist/old.cjs")
  process.sleep(1100)

  let #(result, _, stderr) = build_fixture(root)
  assert Ok(Nil) == result
  assert True
    == string.contains(
      stderr,
      "Warning: dist contains files that this build did not write.",
    )
}

pub fn fixture_project_esbuild_failure_test() {
  let root = fixture("failure")
  let assert Ok(_) = gleam_build(root)
  let assert Ok(_) =
    simplifile.delete(
      root <> "/build/dev/javascript/fixture_action/fixture_action_pre.mjs",
    )

  let #(result, _, stderr) = build(root)
  assert Error(error.EsbuildFailed(["pre"])) == result
  assert True == string.contains(stderr, "esbuild exited with status")
}

pub fn fixture_project_version_mismatch_test() {
  let root = fixture("version-mismatch")
  let #(result, _, _) = build_fixture(root)
  assert Ok(Nil) == result

  let assert Ok(cfg) = config.read(root:, checks: [])
  let cfg = config.Config(..cfg, esbuild_version: "0.0.1", autoinstall: False)
  assert Error(error.EsbuildVersionMismatch(
      installed: config.default_esbuild_version,
      expected: "0.0.1",
    ))
    == pontil_build.dispatch_build(settings(root), cfg)
}

pub fn fixture_project_install_is_idempotent_test() {
  let root = fixture("install")
  let #(result, _, _) = build_fixture(root)
  assert Ok(Nil) == result

  let assert Ok(cfg) = config.read(root:, checks: [])
  let #(installed, stdout) =
    take.with_stdout(fn() { pontil_build.dispatch_install(settings(root), cfg) })
  assert Ok(Nil) == installed
  assert True == string.contains(stdout, "is already installed")
}

fn fixture(name: String) -> String {
  let root = "build/fixture-tests/" <> name
  let assert Ok(_) = simplifile.delete_all([root])
  let assert Ok(_) = simplifile.create_directory_all(root)
  let assert Ok(_) = simplifile.copy_directory("fixture_project", root)
  root
}

fn build_fixture(
  root: String,
) -> #(Result(Nil, error.BuildError), String, String) {
  let assert Ok(_) = gleam_build(root)
  build(root)
}

fn build(root: String) -> #(Result(Nil, error.BuildError), String, String) {
  let assert Ok(cfg) = config.read(root:, checks: [])
  let #(#(result, stdout), stderr) =
    take.with_stderr(fn() {
      take.with_stdout(fn() { pontil_build.dispatch_build(settings(root), cfg) })
    })
  #(result, stdout, stderr)
}

fn gleam_build(root: String) -> Result(String, #(Int, String)) {
  shellout.command(
    run: "gleam",
    with: ["build", "--target", "javascript"],
    in: root,
    opt: [],
  )
}

fn settings(root: String) -> pontil_build.Settings {
  pontil_build.configure()
  |> pontil_build.project_root(root)
  |> pontil_build.esbuild_directory(esbuild.default_directory("."))
}

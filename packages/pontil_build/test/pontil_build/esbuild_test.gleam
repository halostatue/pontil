import gleam/list
import gleam/string
import pontil_build/config.{
  type Config, type Target, AnalyzeOn, AnalyzeVerbose, Config, Main, MinifyNone,
  MinifySelected, Post, Target,
}
import pontil_build/esbuild
import simplifile

pub fn build_args_defaults_test() {
  let args =
    esbuild.build_args(
      config: default_config(),
      target: main_target(),
      js_dir: "./build/dev/javascript/my_action",
    )

  assert [
      "./build/dev/javascript/my_action/gleam.main.mjs",
      "--bundle",
      "--format=cjs",
      "--platform=node",
      "--target=esnext",
      "--outfile=dist/my_action.cjs",
      "--minify",
      "--legal-comments=external",
    ]
    == args
}

pub fn build_args_target_settings_test() {
  let target =
    Target(
      hook: Post,
      entry: "my_action/post.gleam",
      outfile: "post.cjs",
      minify: MinifySelected(["whitespace", "syntax"]),
      analyze: AnalyzeVerbose,
      raw: ["--log-level=warning", "--drop:debugger"],
    )

  let args =
    esbuild.build_args(
      config: Config(..default_config(), outdir: "output"),
      target:,
      js_dir: "./build/prod/javascript/my_action",
    )

  assert [
      "./build/prod/javascript/my_action/gleam.post.mjs",
      "--bundle",
      "--format=cjs",
      "--platform=node",
      "--target=esnext",
      "--outfile=output/post.cjs",
      "--minify-whitespace",
      "--minify-syntax",
      "--analyze=verbose",
      "--legal-comments=external",
      "--log-level=warning",
      "--drop:debugger",
    ]
    == args
}

pub fn build_args_no_minify_analyze_on_test() {
  let args =
    esbuild.build_args(
      config: default_config(),
      target: Target(..main_target(), minify: MinifyNone, analyze: AnalyzeOn),
      js_dir: "x",
    )

  assert False == list.contains(args, "--minify")
  assert True == list.contains(args, "--analyze")
}

pub fn build_args_legal_comments_eof_test() {
  let args =
    esbuild.build_args(
      config: Config(..default_config(), legal_comments: "eof"),
      target: main_target(),
      js_dir: "x",
    )

  assert False
    == list.any(args, fn(a) { string.starts_with(a, "--legal-comments=") })
}

pub fn wrapper_name_test() {
  assert "gleam.main.mjs" == esbuild.wrapper_name(main_target())
  assert "gleam.post.mjs"
    == esbuild.wrapper_name(Target(..main_target(), hook: Post))
}

pub fn write_entry_wrapper_test() {
  let root = "build/test-tmp/wrapper"
  let js_dir = "./build/dev/javascript/my_action"
  let assert Ok(_) = simplifile.delete_all([root])
  let assert Ok(_) = simplifile.create_directory_all(root <> "/" <> js_dir)

  let target =
    Target(..main_target(), hook: Post, entry: "my_action/post.gleam")
  let assert Ok(Nil) = esbuild.write_entry_wrapper(root:, js_dir:, target:)

  let assert Ok(content) =
    simplifile.read(root <> "/build/dev/javascript/my_action/gleam.post.mjs")
  assert "import { main } from \"./my_action/post.mjs\";main?.();\n" == content
}

pub fn write_entry_wrapper_missing_dir_test() {
  let assert Error(_) =
    esbuild.write_entry_wrapper(
      root: "build/test-tmp/does-not-exist",
      js_dir: "./nowhere",
      target: main_target(),
    )
}

pub fn js_build_dir_test() {
  let root = "build/test-tmp/js-build-dir"
  let assert Ok(_) = simplifile.delete_all([root])
  let assert Ok(_) = simplifile.create_directory_all(root)

  assert "./build/dev/javascript/my_action"
    == esbuild.js_build_dir(root, "my_action")

  let assert Ok(_) =
    simplifile.create_directory_all(root <> "/build/prod/javascript/my_action")
  assert "./build/prod/javascript/my_action"
    == esbuild.js_build_dir(root, "my_action")
}

pub fn platform_package_name_succeeds_test() {
  let assert Ok(_) = esbuild.platform_package_name()
}

pub fn exe_name_test() {
  assert "esbuild" == esbuild.exe_name()
}

pub fn exe_path_test() {
  assert "/opt/esbuild/package/bin/esbuild" == esbuild.exe_path("/opt/esbuild")
}

pub fn default_directory_test() {
  assert "./build/dev/bin" == esbuild.default_directory(".")
  assert "project/build/dev/bin" == esbuild.default_directory("project")
}

pub fn not_installed_test() {
  assert False == esbuild.is_installed("build/test-tmp/no-esbuild")
  let assert Error(Nil) = esbuild.installed_version("build/test-tmp/no-esbuild")
}

fn default_config() -> Config {
  Config(
    project_name: "my_action",
    esbuild_version: "0.28.2",
    autoinstall: True,
    outdir: "dist",
    legal_comments: "external",
    targets: [main_target()],
  )
}

fn main_target() -> Target {
  Target(
    hook: Main,
    entry: "my_action.gleam",
    outfile: "my_action.cjs",
    minify: config.MinifyAll,
    analyze: config.AnalyzeOff,
    raw: [],
  )
}

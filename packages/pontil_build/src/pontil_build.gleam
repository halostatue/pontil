//// `pontil_build` bundles Gleam GitHub Actions into CommonJS files using
//// esbuild.
////
//// Run with `gleam run -m pontil_build [command]`; the default command is
//// `build`, and `gleam run -m pontil_build help` lists the others.
//// Configuration is read from `[tools.pontil_build]` in `gleam.toml`.
////
//// `build` and `install` can also be called from Gleam. They use the current
//// directory as the project root; to use another root or esbuild install
//// directory, create settings with `configure`, change them, and pass them to
//// `dispatch_build` or `dispatch_install`.
////
//// Based on [esgleam](https://esgleam.hexdocs.pm).

import filepath
import gleam/io
import gleam/option.{type Option, None, Some}
import gleam/result
import pontil_build/config.{type Config}
import pontil_build/error.{type BuildError}
import pontil_build/esbuild
import pontil_build/internal/suggest
import pontil_build/migrate
import shellout
import simplifile

/// Settings for `dispatch_build` and `dispatch_install`.
pub opaque type Settings {
  Settings(root: String, esbuild_directory: Option(String))
}

/// A command-line command.
@internal
pub type Command {
  Build
  Install
  Migrate(dry_run: Bool)
  Check
  Help
}

pub fn main() -> Nil {
  case run(shellout.arguments()) {
    Ok(Nil) -> Nil
    Error(e) -> {
      io.println_error("Error: " <> error.describe_error(e))
      halt(1)
    }
  }
}

/// Default settings: the current directory is the project root, and esbuild is
/// installed in `build/dev/bin` under the project root.
pub fn configure() -> Settings {
  Settings(root: ".", esbuild_directory: None)
}

/// Configures the project root, the directory containing `gleam.toml`.
pub fn project_root(settings: Settings, root: String) -> Settings {
  Settings(..settings, root:)
}

/// Configures the directory esbuild is installed in and run from.
pub fn esbuild_directory(settings: Settings, directory: String) -> Settings {
  Settings(..settings, esbuild_directory: Some(directory))
}

/// Bundles every target in `config` from the current directory, installing
/// esbuild first when `autoinstall` is set.
///
/// The Gleam JavaScript build must already exist.
pub fn build(config: Config) -> Result(Nil, BuildError) {
  dispatch_build(configure(), config)
}

/// Bundles every target in `config` with custom settings.
pub fn dispatch_build(
  settings: Settings,
  config: Config,
) -> Result(Nil, BuildError) {
  let directory = install_directory(settings)
  use _ <- result.try(esbuild.ensure_installed(config, directory))
  esbuild.bundle(config:, root: settings.root, exe: esbuild.exe_path(directory))
}

/// Installs the configured esbuild version unless it is already installed.
pub fn install(config: Config) -> Result(Nil, BuildError) {
  dispatch_install(configure(), config)
}

/// Installs the configured esbuild version with custom settings.
pub fn dispatch_install(
  settings: Settings,
  config: Config,
) -> Result(Nil, BuildError) {
  let directory = install_directory(settings)

  case esbuild.installed_version(directory) {
    Ok(version) if version == config.esbuild_version -> {
      io.println("esbuild " <> version <> " is already installed")
      Ok(Nil)
    }
    _ -> esbuild.install(version: config.esbuild_version, directory:)
  }
}

/// Parse command-line arguments. Only an empty list means `build`.
@internal
pub fn parse_command(args: List(String)) -> Result(Command, BuildError) {
  case args {
    [] | ["build"] -> Ok(Build)
    ["install"] -> Ok(Install)
    ["migrate"] -> Ok(Migrate(dry_run: False))
    ["migrate", "--dry-run"] -> Ok(Migrate(dry_run: True))
    ["check"] -> Ok(Check)
    ["help"] | ["--help"] -> Ok(Help)
    ["migrate" as command, "--dry-run", argument, ..]
    | ["--help" as command, argument, ..]
    | ["build" as command, argument, ..]
    | ["install" as command, argument, ..]
    | ["migrate" as command, argument, ..]
    | ["check" as command, argument, ..]
    | ["help" as command, argument, ..] ->
      Error(error.UnexpectedArgument(command:, argument:))
    [command, ..] ->
      Error(error.UnknownCommand(
        command:,
        suggestion: suggest.closest(command, [
          "build", "install", "migrate", "check", "help",
        ]),
      ))
  }
}

/// Run the command named by `args` in the current directory.
@internal
pub fn run(args: List(String)) -> Result(Nil, BuildError) {
  use command <- result.try(parse_command(args))

  case command {
    Build -> {
      use cfg <- result.try(
        config.read(root: ".", checks: [config.CheckDependencyPlacement]),
      )
      use _ <- result.map(build(cfg))
      io.println("Bundle complete.")
    }
    Install -> {
      use cfg <- result.try(config.read(root: ".", checks: []))
      install(cfg)
    }
    Check -> {
      use _ <- result.map(
        config.read(root: ".", checks: [config.CheckDependencyPlacement]),
      )
      io.println("Configuration is valid.")
    }
    Migrate(dry_run:) -> run_migrate("gleam.toml", dry_run)
    Help -> {
      io.println(usage)
      Ok(Nil)
    }
  }
}

const usage =
  "Usage: gleam run -m pontil_build [command]

Commands:
  build              Bundle all targets (default)
  install            Download the configured esbuild version
  migrate            Rewrite pontil_build v1 configuration in gleam.toml
  migrate --dry-run  Print the migrated gleam.toml without writing it
  check              Validate the configuration
  help, --help       Show this help"

fn run_migrate(path: String, dry_run: Bool) -> Result(Nil, BuildError) {
  use content <- result.try(
    simplifile.read(path)
    |> result.map_error(error.ConfigFileError(path, _)),
  )
  use migration <- result.try(migrate.migrate(content))

  case migration, dry_run {
    migrate.Unchanged, _ -> {
      io.println(path <> " does not need migration.")
      Ok(Nil)
    }
    migrate.Migrated(content), True -> {
      io.print(content)
      Ok(Nil)
    }
    migrate.Migrated(content), False -> {
      use _ <- result.map(
        simplifile.write(content, to: path)
        |> result.map_error(error.ConfigWriteError(path, _)),
      )
      io.println(
        "Migrated "
        <> path
        <> ". Run `gleam run -m pontil_build check` to validate the result.",
      )
    }
  }
}

fn install_directory(settings: Settings) -> String {
  let directory =
    option.lazy_unwrap(settings.esbuild_directory, fn() {
      esbuild.default_directory(settings.root)
    })

  // esbuild runs with the project root as its working directory, so a relative
  // binary path would resolve against the wrong directory.
  case filepath.is_absolute(directory) {
    True -> directory
    False ->
      simplifile.current_directory()
      |> result.map(filepath.join(_, directory))
      |> result.unwrap(directory)
  }
}

@external(erlang, "erlang", "halt")
fn halt(code: Int) -> Nil

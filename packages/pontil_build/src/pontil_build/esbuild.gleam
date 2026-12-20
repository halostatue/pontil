//// esbuild download, location, and invocation.
////
//// Handles platform detection, binary acquisition from npm, and building the
//// esbuild command line.
////
//// Paths passed to these functions are joined with the project root; esbuild
//// runs with the project root as its working directory.

import filepath
import gleam/bool
import gleam/erlang/process
import gleam/http/request
import gleam/httpc
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import pontil/platform
import pontil_build/config.{type Config, type Target}
import pontil_build/error.{type BuildError}
import shellout
import simplifile
import star

/// Map `pontil_platform` Os/Arch to the esbuild npm package name component.
/// Returns Error if the platform has no esbuild binary.
pub fn platform_package_name() -> Result(String, BuildError) {
  let os = platform.os()
  let arch = platform.arch()

  let os_str = case os {
    platform.Darwin -> Ok("darwin")
    platform.Linux -> Ok("linux")
    platform.Win32 -> Ok("win32")
    platform.FreeBsd -> Ok("freebsd")
    platform.OpenBsd -> Ok("openbsd")
    platform.SunOs -> Ok("sunos")
    _ -> Error(platform.os_to_string(os))
  }

  let arch_str = case arch {
    platform.X64 -> Ok("x64")
    platform.X86 -> Ok("ia32")
    platform.Arm64 -> Ok("arm64")
    platform.Arm -> Ok("arm")
    _ -> Error(platform.arch_to_string(arch))
  }

  case os_str, arch_str {
    Ok(o), Ok(a) -> {
      let name = o <> "-" <> a
      case is_valid_platform(name) {
        True -> Ok(name)
        False ->
          Error(error.UnsupportedPlatform(
            os: platform.os_to_string(os),
            arch: platform.arch_to_string(arch),
          ))
      }
    }
    Error(o), _ ->
      Error(error.UnsupportedPlatform(
        os: o,
        arch: platform.arch_to_string(arch),
      ))
    _, Error(a) ->
      Error(error.UnsupportedPlatform(os: platform.os_to_string(os), arch: a))
  }
}

/// The esbuild executable name for the current platform.
pub fn exe_name() -> String {
  case platform.os() {
    platform.Win32 -> "esbuild.exe"
    _ -> "esbuild"
  }
}

/// The default esbuild install directory for a project root.
pub fn default_directory(root: String) -> String {
  filepath.join(root, "build/dev/bin")
}

/// Full path to the esbuild binary in an install directory.
pub fn exe_path(directory: String) -> String {
  directory <> "/package/bin/" <> exe_name()
}

/// Check if esbuild is installed in `directory`.
pub fn is_installed(directory: String) -> Bool {
  simplifile.is_file(exe_path(directory)) |> result.unwrap(or: False)
}

/// The version reported by the esbuild binary in `directory`.
pub fn installed_version(directory: String) -> Result(String, Nil) {
  use <- bool.guard(!is_installed(directory), return: Error(Nil))

  shellout.command(
    run: exe_path(directory),
    with: ["--version"],
    in: ".",
    opt: [],
  )
  |> result.map(string.trim)
  |> result.replace_error(Nil)
}

/// Download and install esbuild `version` for the current platform into
/// `directory`.
pub fn install(
  version version: String,
  directory directory: String,
) -> Result(Nil, BuildError) {
  use pkg_name <- result.try(platform_package_name())

  let url =
    "https://registry.npmjs.org/@esbuild/"
    <> pkg_name
    <> "/-/"
    <> pkg_name
    <> "-"
    <> version
    <> ".tgz"

  io.println("Downloading esbuild " <> version <> " for " <> pkg_name)
  io.println("  " <> url)

  use req <- result.try(
    request.to(url)
    |> result.replace_error(error.DownloadFailed("Invalid URL: " <> url)),
  )

  let req = request.set_header(req, "accept", "application/octet-stream")

  use resp <- result.try(
    httpc.configure()
    |> httpc.follow_redirects(True)
    |> httpc.timeout(120_000)
    |> httpc.dispatch_bits(request.map(req, fn(_) { <<>> }))
    |> result.map_error(fn(e) {
      error.DownloadFailed("HTTP request failed: " <> describe_httpc_error(e))
    }),
  )

  case resp.status {
    200 -> {
      let filter = star.Only(["package/bin/" <> exe_name()])

      use _ <- result.try(
        simplifile.create_directory_all(directory)
        |> result.replace_error(error.ExtractionFailed(
          "Could not create " <> directory,
        )),
      )

      star.extract(
        from: star.FromData(resp.body),
        to: directory,
        compression: star.Gzip,
        filter: filter,
        on_conflict: star.Overwrite,
      )
      |> result.map_error(fn(e) {
        error.ExtractionFailed(
          "tar extraction failed: " <> describe_star_error(e),
        )
      })
      |> result.map(fn(_) {
        io.println("Installed esbuild to " <> exe_path(directory))
      })
    }
    status ->
      Error(error.DownloadFailed(
        "HTTP " <> int.to_string(status) <> " from " <> url,
      ))
  }
}

/// Ensure the configured esbuild version is available in `directory`,
/// installing it if `autoinstall` is set.
pub fn ensure_installed(
  config: Config,
  directory: String,
) -> Result(Nil, BuildError) {
  case installed_version(directory), config.autoinstall {
    Ok(version), _ if version == config.esbuild_version -> Ok(Nil)
    _, True -> install(version: config.esbuild_version, directory:)
    Ok(version), False ->
      Error(error.EsbuildVersionMismatch(
        installed: version,
        expected: config.esbuild_version,
      ))
    Error(Nil), False -> Error(error.EsbuildNotInstalled)
  }
}

/// Resolve the JavaScript build output directory for the project, relative to
/// `root`. Prefers `build/prod/javascript/{name}` if it exists, otherwise falls
/// back to `build/dev/javascript/{name}`.
pub fn js_build_dir(root: String, project_name: String) -> String {
  let prod = "./build/prod/javascript/" <> project_name
  case simplifile.is_directory(filepath.join(root, prod)) {
    Ok(True) -> prod
    _ -> "./build/dev/javascript/" <> project_name
  }
}

/// The entry wrapper filename for a target: `gleam.{hook}.mjs`.
pub fn wrapper_name(target: Target) -> String {
  "gleam." <> config.hook_name(target.hook) <> ".mjs"
}

/// Build the esbuild command arguments for one target. `js_dir` is the
/// JavaScript build directory from `js_build_dir`.
pub fn build_args(
  config cfg: Config,
  target target: Target,
  js_dir js_dir: String,
) -> List(String) {
  let entry_path = js_dir <> "/" <> wrapper_name(target)

  let outfile = cfg.outdir <> "/" <> target.outfile

  list.flatten([
    [entry_path, "--bundle"],
    ["--format=cjs"],
    ["--platform=node"],
    ["--target=esnext"],
    ["--outfile=" <> outfile],
    config.minify_flags(target.minify),
    config.analyze_flags(target.analyze),
    config.legal_comments_flag(cfg.legal_comments),
    target.raw,
  ])
}

/// Generate the entry wrapper that calls the target entry module's `main()`.
pub fn write_entry_wrapper(
  root root: String,
  js_dir js_dir: String,
  target target: Target,
) -> Result(Nil, BuildError) {
  let entry_rel = string.replace(target.entry, ".gleam", with: ".mjs")

  let wrapper_path = filepath.join(root, js_dir <> "/" <> wrapper_name(target))

  let content = "import { main } from \"./" <> entry_rel <> "\";main?.();\n"

  simplifile.write(content, to: wrapper_path)
  |> result.map_error(error.WrapperWriteFailed(wrapper_path, _))
}

/// Bundle every target with the esbuild binary at `exe`.
///
/// Targets are built in parallel. Each target's command and esbuild output are
/// printed in hook order after all targets finish, and the bundle fails if any
/// target fails or does not create its `outfile`. A warning is printed when
/// `outdir` contains files that this build did not write.
pub fn bundle(
  config cfg: Config,
  root root: String,
  exe exe: String,
) -> Result(Nil, BuildError) {
  let outdir = filepath.join(root, cfg.outdir)

  use _ <- result.try(
    simplifile.create_directory_all(outdir)
    |> result.map_error(error.OutputDirFailed(outdir, _)),
  )

  let started = now_seconds()
  let js_dir = js_build_dir(root, cfg.project_name)

  use _ <- result.try(
    list.try_each(cfg.targets, fn(target) {
      write_entry_wrapper(root:, js_dir:, target:)
    }),
  )

  let results = run_targets(cfg, root, exe, js_dir)
  list.each(results, print_result(exe, _))

  let failed =
    results
    |> list.filter(fn(entry) { result.is_error(entry.2) })
    |> list.map(fn(entry) { config.hook_name(entry.0.hook) })

  use <- bool.guard(failed != [], return: Error(error.EsbuildFailed(failed)))

  use _ <- result.try(
    list.try_each(cfg.targets, fn(target) {
      let path = filepath.join(outdir, target.outfile)
      case simplifile.is_file(path) {
        Ok(True) -> Ok(Nil)
        _ -> Error(error.OutputMissing(cfg.outdir <> "/" <> target.outfile))
      }
    }),
  )

  case has_unwritten_file(outdir, started) {
    True ->
      io.println_error(
        "Warning: "
        <> cfg.outdir
        <> " contains files that this build did not write. Make sure there are no files in "
        <> cfg.outdir
        <> " that should not be there.",
      )
    False -> Nil
  }

  Ok(Nil)
}

type TargetResult =
  #(Target, List(String), Result(String, #(Int, String)))

fn run_targets(
  cfg: Config,
  root: String,
  exe: String,
  js_dir: String,
) -> List(TargetResult) {
  let subject = process.new_subject()

  let indexed =
    list.index_map(cfg.targets, fn(target, index) { #(index, target) })

  list.each(indexed, fn(entry) {
    let #(index, target) = entry
    let args = build_args(config: cfg, target:, js_dir:)

    process.spawn(fn() {
      let output = shellout.command(run: exe, with: args, in: root, opt: [])
      process.send(subject, #(index, #(target, args, output)))
    })

    Nil
  })

  indexed
  |> list.map(fn(_) { process.receive_forever(subject) })
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
  |> list.map(fn(entry) { entry.1 })
}

fn print_result(exe: String, entry: TargetResult) -> Nil {
  let #(_, args, output) = entry
  io.println("$ " <> exe <> " " <> string.join(args, " "))

  case output {
    Ok(output) ->
      case string.is_empty(string.trim(output)) {
        True -> Nil
        False -> io.println(output)
      }
    Error(#(status, output)) ->
      io.println_error(
        output <> "esbuild exited with status " <> int.to_string(status),
      )
  }
}

fn has_unwritten_file(outdir: String, started: Int) -> Bool {
  // This only decides whether to print a warning, so unreadable entries count
  // as written.
  simplifile.read_directory(outdir)
  |> result.map(
    list.any(_, fn(name) {
      simplifile.file_info(filepath.join(outdir, name))
      |> result.map(fn(info) {
        simplifile.file_info_type(info) == simplifile.Directory
        || info.mtime_seconds < started
      })
      |> result.unwrap(False)
    }),
  )
  |> result.unwrap(False)
}

fn now_seconds() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn describe_httpc_error(error: httpc.HttpError) -> String {
  case error {
    httpc.InvalidUtf8Response -> "Expected only UTF-8 data, got non-UTF-8 data"
    httpc.FailedToConnect(ip4:, ip6:) ->
      "Failed to connect " <> describe_httpc_connect_error(ip4, ip6)
    httpc.ResponseTimeout -> "Response timed out"
  }
}

fn describe_httpc_connect_error(
  ip4: httpc.ConnectError,
  ip6: httpc.ConnectError,
) -> String {
  let describe = fn(error: httpc.ConnectError) -> Option(String) {
    case error {
      httpc.Posix(code: "") -> None
      httpc.Posix(code:) -> Some("POSIX (code " <> code <> ")")
      httpc.TlsAlert(code: "", detail: "") -> None
      httpc.TlsAlert(code: "", detail:) ->
        Some("TLS Alert (detail " <> detail <> ")")
      httpc.TlsAlert(code:, detail: "") ->
        Some("TLS Alert (code " <> code <> ")")
      httpc.TlsAlert(code:, detail:) ->
        Some("TLS Alert (code " <> code <> ", detail " <> detail <> ")")
    }
  }

  case describe(ip4), describe(ip6) {
    None, None -> "Connection failure (unknown reasons)"
    Some(v4), None -> "Connection failure IPv4: " <> v4
    None, Some(v6) -> "Connection failure IPv6: " <> v6
    Some(v4), Some(v6) ->
      "Connection failure IPv4: " <> v4 <> " and IPv6: " <> v6
  }
}

fn describe_star_error(error: star.Error) -> String {
  case error {
    star.BadHeader -> "esbuild archive contains a malformed header block"
    star.UnexpectedEof ->
      "esbuild archive stream ended before a complete entry was read"
    star.FileNotFound(path:) ->
      "esbuild archive extraction - path does not exist " <> path
    star.PermissionDenied(path:) ->
      "esbuild archive extraction - permission denied to path " <> path
    star.Unsupported(reason:) ->
      "esbuild archive contains unsupported tar feature: " <> reason
    star.Other(message:) -> "esbuild error: " <> message
  }
}

fn is_valid_platform(name: String) -> Bool {
  case name {
    "android-arm" | "android-arm64" | "android-x64" -> True
    "darwin-arm64" | "darwin-x64" -> True
    "freebsd-arm64" | "freebsd-x64" -> True
    "linux-arm" | "linux-arm64" | "linux-ia32" | "linux-x64" -> True
    "openbsd-x64" -> True
    "sunos-x64" -> True
    "win32-ia32" | "win32-x64" -> True
    _ -> False
  }
}

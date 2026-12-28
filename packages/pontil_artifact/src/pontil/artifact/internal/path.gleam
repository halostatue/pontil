//// Path resolution for artifact uploads.

// Windows volume-prefix parsing is adapted from
// https://github.com/lpil/filepath/pull/7 (Apache-2.0).

import filepath
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pontil/artifact/error.{type PontilArtifactError}
import pontil/platform
import simplifile

/// A path resolved against an upload root directory.
pub type ResolvedFile {
  ResolvedFile(relative: String, absolute: String)
}

type WindowsVolume {
  Drive(letter: String)
}

/// Resolves an upload root directory and returns its canonical path.
pub fn validate_root_directory(
  root_directory: String,
) -> Result(String, PontilArtifactError) {
  use <- bool.lazy_guard(!platform.is_windows(), return: fn() {
    resolve_directory(root_directory, root_directory)
  })

  use cwd <- result.try(current_directory())
  use root <- result.try(
    windows_absolute(cwd, root_directory)
    |> result.replace_error(
      error.validation(error.InvalidFilePath(root_directory)),
    ),
  )
  resolve_directory(root, root_directory)
}

/// Resolves files against an upload root directory, returning paths relative to
/// that root. Inputs may be relative to the working directory or absolute.
pub fn resolve_upload_files(
  root_directory root_directory: String,
  files files: List(String),
) -> Result(List(String), PontilArtifactError) {
  use root <- result.try(validate_root_directory(root_directory))
  use cwd <- result.try(current_directory())
  use relative <- result.try(resolve_upload_files_for(
    windows: platform.is_windows(),
    cwd: cwd,
    root_directory: root_directory,
    files: files,
  ))
  use _ <- result.try(
    list.try_map(relative, fn(path) {
      resolve_relative_file(root:, path:)
      |> result.map(fn(_) { Nil })
    }),
  )
  Ok(relative)
}

/// Resolves a root-relative file for reading and archive naming.
pub fn resolve_relative_file(
  root root: String,
  path path: String,
) -> Result(ResolvedFile, PontilArtifactError) {
  use relative <- result.try(
    relative_path_for(platform.is_windows(), path)
    |> result.replace_error(error.validation(error.InvalidFilePath(path))),
  )
  let absolute = filepath.join(root, relative)
  use canonical <- result.try(
    simplifile.resolve(absolute)
    |> result.map_error(fn(file_error) {
      error.transfer(error.FileError(path, file_error))
    }),
  )
  use _ <- result.try(
    relative_name(path: canonical, root: root)
    |> result.replace_error(error.validation(error.InvalidFilePath(path))),
  )
  Ok(ResolvedFile(relative:, absolute: canonical))
}

/// Pure path-resolution helper used by tests and callers that need to validate
/// paths without touching the filesystem.
pub fn resolve_upload_files_for(
  windows windows: Bool,
  cwd cwd: String,
  root_directory root_directory: String,
  files files: List(String),
) -> Result(List(String), PontilArtifactError) {
  case windows {
    True -> resolve_upload_files_for_windows(cwd:, root_directory:, files:)
    False -> resolve_upload_files_for_posix(cwd:, root_directory:, files:)
  }
}

/// Returns a path relative to a root using the host's path semantics.
pub fn relative_name(
  path path: String,
  root root: String,
) -> Result(String, PontilArtifactError) {
  let windows = is_windows_path(path) || is_windows_path(root)
  let path_segments = segments_of(path)
  let root_segments = segments_of(root)
  case strip_root(path_segments, root_segments, windows) {
    Ok([]) -> Ok(base_name(path))
    Ok(relative) -> Ok(string.join(relative, with: "/"))
    Error(Nil) -> Error(error.validation(error.InvalidFilePath(path)))
  }
}

pub fn resolve_upload_files_for_windows(
  cwd cwd: String,
  root_directory root_directory: String,
  files files: List(String),
) -> Result(List(String), PontilArtifactError) {
  use root <- result.try(
    windows_absolute(cwd, root_directory)
    |> result.replace_error(
      error.validation(error.InvalidFilePath(root_directory)),
    ),
  )
  list.try_map(files, fn(file) {
    use relative <- result.try(
      windows_input_relative(cwd, root, file)
      |> result.replace_error(error.validation(error.InvalidFilePath(file))),
    )
    Ok(relative)
  })
}

pub fn resolve_upload_files_for_posix(
  cwd cwd: String,
  root_directory root_directory: String,
  files files: List(String),
) -> Result(List(String), PontilArtifactError) {
  use root <- result.try(
    posix_absolute(cwd, root_directory)
    |> result.replace_error(
      error.validation(error.InvalidFilePath(root_directory)),
    ),
  )
  list.try_map(files, fn(file) {
    use relative <- result.try(
      posix_input_relative(cwd, root, file)
      |> result.replace_error(error.validation(error.InvalidFilePath(file))),
    )
    Ok(relative)
  })
}

/// Normalizes a root-relative path for tests.
pub fn relative_path_for(windows: Bool, path: String) -> Result(String, Nil) {
  case windows {
    True -> windows_relative_path(path)
    False -> posix_relative_path(path)
  }
}

fn resolve_directory(
  path: String,
  original: String,
) -> Result(String, PontilArtifactError) {
  use resolved <- result.try(
    simplifile.resolve(path)
    |> result.map_error(fn(file_error) {
      error.transfer(error.FileError(original, file_error))
    }),
  )
  use is_directory <- result.try(
    simplifile.is_directory(resolved)
    |> result.map_error(fn(file_error) {
      error.transfer(error.FileError(original, file_error))
    }),
  )
  use <- bool.guard(
    !is_directory,
    return: Error(error.validation(error.InvalidFilePath(original))),
  )
  Ok(resolved)
}

fn current_directory() -> Result(String, PontilArtifactError) {
  simplifile.current_directory()
  |> result.map_error(fn(file_error) {
    error.transfer(error.FileError(".", file_error))
  })
}

fn posix_relative_path(path: String) -> Result(String, Nil) {
  use <- bool.guard(string.starts_with(path, "/"), return: Error(Nil))
  path
  |> string.split(on: "/")
  |> normalise_segments
  |> result.map(fn(segments) {
    case segments {
      [] -> "."
      _ -> string.join(segments, with: "/")
    }
  })
}

fn windows_relative_path(path: String) -> Result(String, Nil) {
  case windows_volume_kind(path) {
    Ok(None) -> {
      use <- bool.guard(starts_separator(path), return: Error(Nil))
      path
      |> split_windows_path
      |> normalise_segments
      |> result.map(fn(segments) {
        case segments {
          [] -> "."
          _ -> string.join(segments, with: "/")
        }
      })
    }
    _ -> Error(Nil)
  }
}

fn posix_absolute(cwd: String, path: String) -> Result(String, Nil) {
  let base = case string.starts_with(path, "/") {
    True -> []
    False -> posix_segments(cwd)
  }
  use segments <- result.try(
    normalise_segments(list.append(base, posix_segments(path))),
  )
  Ok("/" <> string.join(segments, with: "/"))
}

fn posix_input_relative(
  cwd: String,
  root: String,
  file: String,
) -> Result(String, Nil) {
  use root <- result.try(posix_absolute(cwd, root))
  use file <- result.try(posix_absolute(cwd, file))
  relative_to_root(posix_segments(root), posix_segments(file), False)
}

fn posix_segments(path: String) -> List(String) {
  path
  |> string.split(on: "/")
  |> list.filter(fn(segment) { segment != "" })
}

fn windows_absolute(cwd: String, path: String) -> Result(String, Nil) {
  case windows_volume_kind(path) {
    Error(Nil) -> Error(Nil)
    Ok(Some(Drive(letter))) -> {
      use segments <- result.try(
        split_windows_path(windows_volume_rest(path))
        |> normalise_segments,
      )
      Ok(windows_path(letter, segments))
    }
    Ok(None) -> {
      use <- bool.guard(starts_separator(path), return: Error(Nil))
      use <- bool.guard(path == cwd, return: Error(Nil))
      use cwd <- result.try(windows_absolute(cwd, cwd))
      let segments = split_windows_path(path)
      use segments <- result.try(normalise_segments(segments))
      Ok(windows_join(cwd, segments))
    }
  }
}

fn windows_input_relative(
  cwd: String,
  root: String,
  file: String,
) -> Result(String, Nil) {
  use root <- result.try(windows_absolute(cwd, root))
  use file <- result.try(windows_absolute(cwd, file))
  relative_to_root_windows(root, file)
}

fn windows_join(root: String, segments: List(String)) -> String {
  case segments {
    [] -> root
    _ -> root <> "/" <> string.join(segments, with: "/")
  }
}

fn windows_path(volume: String, segments: List(String)) -> String {
  case segments {
    [] -> volume <> ":/"
    _ -> volume <> ":/" <> string.join(segments, with: "/")
  }
}

fn relative_to_root_windows(root: String, path: String) -> Result(String, Nil) {
  use root_volume <- result.try(windows_volume_kind(root))
  use path_volume <- result.try(windows_volume_kind(path))
  case root_volume, path_volume {
    Some(Drive(root_drive)), Some(Drive(path_drive)) -> {
      use <- bool.guard(root_drive != path_drive, return: Error(Nil))
      relative_to_root(
        split_windows_path(windows_volume_rest(root)),
        split_windows_path(windows_volume_rest(path)),
        True,
      )
    }
    _, _ -> Error(Nil)
  }
}

fn relative_to_root(
  root_segments: List(String),
  path_segments: List(String),
  case_insensitive: Bool,
) -> Result(String, Nil) {
  case strip_root(path_segments, root_segments, case_insensitive) {
    Ok([]) -> Ok(".")
    Ok(relative) -> Ok(string.join(relative, with: "/"))
    Error(Nil) -> Error(Nil)
  }
}

fn strip_root(
  path: List(String),
  root: List(String),
  case_insensitive: Bool,
) -> Result(List(String), Nil) {
  case root {
    [] -> Ok(path)
    [root_segment, ..root_rest] ->
      case path {
        [path_segment, ..path_rest] -> {
          let equal = case case_insensitive {
            True ->
              string.lowercase(path_segment) == string.lowercase(root_segment)
            False -> path_segment == root_segment
          }
          case equal {
            True -> strip_root(path_rest, root_rest, case_insensitive)
            False -> Error(Nil)
          }
        }
        [] -> Error(Nil)
      }
  }
}

fn normalise_segments(segments: List(String)) -> Result(List(String), Nil) {
  use normalised <- result.try(
    list.try_fold(segments, [], fn(acc, segment) {
      case segment {
        "" | "." -> Ok(acc)
        ".." ->
          case list.reverse(acc) {
            [_, ..rest] -> Ok(list.reverse(rest))
            [] -> Error(Nil)
          }
        _ -> Ok([segment, ..acc])
      }
    }),
  )
  Ok(list.reverse(normalised))
}

fn split_windows_path(path: String) -> List(String) {
  path
  |> string.split(on: "/")
  |> list.flat_map(string.split(_, on: "\\"))
  |> list.filter(fn(segment) { segment != "" })
}

fn starts_separator(path: String) -> Bool {
  string.starts_with(path, "/") || string.starts_with(path, "\\")
}

fn is_windows_path(path: String) -> Bool {
  case string.to_graphemes(path) {
    [drive, ":", slash, ..] ->
      list.contains(ascii_letters, drive) && { slash == "/" || slash == "\\" }
    ["\\", "\\", ..] -> True
    _ -> False
  }
}

fn segments_of(path: String) -> List(String) {
  case is_windows_path(path) {
    True -> filepath.split_windows(path)
    False -> filepath.split_unix(path)
  }
  |> list.filter(fn(segment) { segment != "" })
}

fn base_name(path: String) -> String {
  path
  |> segments_of
  |> list.last
  |> result.unwrap(path)
}

const ascii_letters = [
  "a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p",
  "q", "r", "s", "t", "u", "v", "w", "x", "y", "z", "A", "B", "C", "D", "E", "F",
  "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V",
  "W", "X", "Y", "Z",
]

// ---------------------------------------------------------------------------
// Windows volume parsing, adapted from lpil/filepath#7.
// ---------------------------------------------------------------------------

fn windows_volume_kind(path: String) -> Result(Option(WindowsVolume), Nil) {
  case split_windows_volume_prefix(path: path) {
    Error(Nil) -> Ok(None)
    Ok(#(prefix, _)) ->
      case prefix {
        "\\\\.\\" <> _ -> Error(Nil)
        "//./" <> _ -> Error(Nil)
        "\\\\?\\" <> _ ->
          case windows_extended_volume(prefix) {
            Ok(volume) -> Ok(Some(volume))
            Error(Nil) -> Error(Nil)
          }
        "//?/" <> _ ->
          case windows_extended_volume(prefix) {
            Ok(volume) -> Ok(Some(volume))
            Error(Nil) -> Error(Nil)
          }
        "\\\\" <> _ -> Error(Nil)
        "//" <> _ -> Error(Nil)
        _ ->
          case windows_drive_letter(prefix) {
            Ok(letter) -> Ok(Some(Drive(letter)))
            Error(Nil) -> Error(Nil)
          }
      }
  }
}

fn windows_extended_volume(prefix: String) -> Result(WindowsVolume, Nil) {
  case windows_drive_letter(string.drop_start(prefix, 4)) {
    Ok(letter) -> Ok(Drive(letter))
    Error(Nil) -> Error(Nil)
  }
}

fn windows_drive_letter(prefix: String) -> Result(String, Nil) {
  case string.to_graphemes(prefix) {
    [letter, ":", slash] if slash == "\\" || slash == "/" ->
      Ok(string.uppercase(letter))
    _ -> Error(Nil)
  }
}

fn windows_volume_rest(path: String) -> String {
  case split_windows_volume_prefix(path: path) {
    Ok(#(_, rest)) -> rest
    Error(Nil) -> ""
  }
}

fn split_windows_volume_prefix(
  path path: String,
) -> Result(#(String, String), Nil) {
  case path {
    "//." as start <> rest | "//?" as start <> rest ->
      split_rest_once(start, "/", rest)
    "\\\\." as start <> rest | "\\\\?" as start <> rest ->
      split_rest_once(start, "\\", rest)
    "//" as start <> rest -> split_rest_twice(start, "/", rest)
    "\\\\" as start <> rest -> split_rest_twice(start, "\\", rest)
    _ -> split_drive_or_relative(path)
  }
}

fn split_drive_or_relative(path: String) -> Result(#(String, String), Nil) {
  case string.split_once(path, on: ":") {
    Ok(#(precolon, postcolon)) -> split_drive_prefix(precolon, postcolon)
    Error(Nil) -> Error(Nil)
  }
}

fn split_drive_prefix(
  precolon: String,
  postcolon: String,
) -> Result(#(String, String), Nil) {
  use <- bool.guard(precolon == "", return: Error(Nil))
  use <- bool.guard(
    string.contains(precolon, "\\") || string.contains(precolon, "/"),
    return: Error(Nil),
  )
  case postcolon {
    "/" <> rest -> Ok(#(precolon <> ":/", rest))
    "\\" <> rest -> Ok(#(precolon <> ":\\", rest))
    _ -> Ok(#(precolon <> ":", postcolon))
  }
}

fn split_rest_once(
  start: String,
  sep: String,
  rest: String,
) -> Result(#(String, String), Nil) {
  case string.split_once(rest, on: sep) {
    Ok(#(drive, rest2)) ->
      case drive {
        "" -> split_rest_once(start <> sep, sep, rest2)
        _ -> Ok(#(start <> drive <> sep, rest2))
      }
    Error(Nil) ->
      case rest {
        "" -> Error(Nil)
        _ -> Ok(#(start <> rest, ""))
      }
  }
}

fn split_rest_twice(
  start: String,
  sep: String,
  rest: String,
) -> Result(#(String, String), Nil) {
  case split_rest_once(start, sep, rest) {
    Error(Nil) -> Error(Nil)
    Ok(#(drive1, rest1)) -> split_rest_once(drive1, sep, rest1)
  }
}

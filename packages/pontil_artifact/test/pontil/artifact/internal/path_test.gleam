import pontil/artifact/internal/path
import pontil/artifact/test_support
import simplifile

pub fn resolves_files_relative_to_the_upload_root_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) =
    simplifile.create_directory_all("test/_temp/input/nested")
  let assert Ok(Nil) =
    simplifile.write("test/_temp/input/nested/file.txt", "contents")
  let assert Ok(absolute) =
    simplifile.resolve("test/_temp/input/nested/file.txt")

  assert Ok(["nested/file.txt"])
    == path.resolve_upload_files("test/_temp/input", [
      "test/_temp/input/nested/file.txt",
    ])
  assert Ok(["nested/file.txt"])
    == path.resolve_upload_files("test/_temp/input", [absolute])
  let assert Error(_) =
    path.resolve_upload_files_for(False, "test/_temp", "test/_temp/input", [
      "test/_temp/other/file.txt",
    ])
  test_support.delete_temp_directory()
}

pub fn resolves_the_root_itself_as_dot_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/input")

  assert Ok(["."])
    == path.resolve_upload_files("test/_temp/input", ["test/_temp/input"])
  test_support.delete_temp_directory()
}

pub fn rejects_escaping_root_relative_paths_test() {
  let assert Error(_) = path.relative_path_for(False, "../escape")
  let assert Error(_) = path.relative_path_for(True, "..\\escape")
  let assert Error(_) = path.relative_path_for(True, "/absolute")
  let assert Error(_) = path.relative_path_for(True, "C:\\absolute")
  let assert Error(_) = path.relative_path_for(True, "C:drive-relative")
  assert Ok("nested/file.txt")
    == path.relative_path_for(True, "nested/file.txt")
}

pub fn resolves_windows_paths_against_the_upload_root_test() {
  let cwd = "F:\\runner\\workspace"
  let root = "F:\\runner\\workspace\\dist"

  assert Ok(["index.cjs"])
    == path.resolve_upload_files_for(True, cwd, root, ["dist\\index.cjs"])
  assert Ok(["index.cjs"])
    == path.resolve_upload_files_for(True, cwd, root, [
      "F:\\runner\\workspace\\dist\\index.cjs",
    ])
  assert Ok(["index.cjs"])
    == path.resolve_upload_files_for(True, cwd, root, [
      "\\\\?\\F:\\runner\\workspace\\dist\\index.cjs",
    ])
}

pub fn rejects_windows_paths_outside_the_upload_root_test() {
  let cwd = "F:\\runner\\workspace"
  let root = "F:\\runner\\workspace\\dist"

  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, ["F:dist\\index.cjs"])
  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, ["G:dist\\index.cjs"])
  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, [
      "\\\\?\\F:\\dist\\index.cjs",
    ])
  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, [
      "\\\\server\\share\\dist\\index.cjs",
    ])
  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, ["//./DEV/index.cjs"])
  let assert Error(_) =
    path.resolve_upload_files_for(True, cwd, root, [
      "\\\\?\\Volume{1234}\\dist\\index.cjs",
    ])
}

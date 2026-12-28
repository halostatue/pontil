import gleam/javascript/promise
import pontil/artifact/error
import pontil/artifact/internal/zip
import pontil/artifact/test_support
import simplifile

fn extract(path: String, destination: String) {
  case simplifile.read_bits(path) {
    Ok(bytes) -> zip.extract_bytes(bytes, destination)
    Error(file_error) ->
      promise.resolve(Error(error.transfer(error.FileError(path, file_error))))
  }
}

pub fn rejects_crc_mismatch_and_encrypted_entries_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let archive = test_support.zip_one("file.txt", "content", True, False)
  let bad_crc = test_support.mutate_zip(archive, "crc")
  let encrypted = test_support.mutate_zip(archive, "encrypted")

  use crc_result <- promise.await(zip.extract_bytes(
    bad_crc,
    "test/_temp/bad-crc",
  ))
  let assert Error(error.Archive(error.InvalidZipArchive(
    error.EntryIntegrityMismatch,
  ))) = crc_result

  use encrypted_result <- promise.await(zip.extract_bytes(
    encrypted,
    "test/_temp/encrypted",
  ))
  let assert Error(error.Archive(error.InvalidZipArchive(
    error.UnsupportedEncryption,
  ))) = encrypted_result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn extracts_store_and_deflate_entries_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let store = test_support.zip_one("store.txt", "stored", False, False)
  let deflate =
    test_support.zip_one("nested/deflate.txt", "compressed", True, False)
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/store.zip", store)
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/deflate.zip", deflate)

  use store_result <- promise.await(extract(
    "test/_temp/store.zip",
    "test/_temp/store",
  ))
  assert Ok(Nil) == store_result
  assert Ok("stored") == simplifile.read("test/_temp/store/store.txt")

  use deflate_result <- promise.await(extract(
    "test/_temp/deflate.zip",
    "test/_temp/deflate",
  ))
  assert Ok(Nil) == deflate_result
  assert Ok("compressed")
    == simplifile.read("test/_temp/deflate/nested/deflate.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn extracts_generated_zip64_headers_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let archive = test_support.zip_one("zip64.txt", "zip64", False, True)
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/zip64.zip", archive)
  use result <- promise.await(extract(
    "test/_temp/zip64.zip",
    "test/_temp/zip64",
  ))
  assert Ok(Nil) == result
  assert Ok("zip64") == simplifile.read("test/_temp/zip64/zip64.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn rejects_extraction_through_symlink_test() {
  case test_support.can_create_symlinks() {
    False -> promise.resolve(Nil)
    True -> {
      let assert Ok(Nil) = test_support.reset_temp_directory()
      let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/extract")
      let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/outside")
      let assert Ok(outside) = simplifile.resolve("test/_temp/outside")
      let assert True =
        test_support.create_symlink(outside, "test/_temp/extract/link")
      let archive =
        test_support.zip_one("link/escaped.txt", "bad", False, False)

      use result <- promise.await(zip.extract_bytes(
        archive,
        "test/_temp/extract",
      ))
      let assert Error(error.Archive(error.UnsafeArchivePath("link/escaped.txt"))) =
        result
      assert Ok(False) == simplifile.is_file("test/_temp/outside/escaped.txt")
      test_support.delete_temp_directory()
      promise.resolve(Nil)
    }
  }
}

pub fn rejects_truncated_and_hostile_archives_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let hostile = test_support.zip_one("../escape.txt", "bad", False, False)
  let assert Ok(Nil) = simplifile.write_bits("test/_temp/hostile.zip", hostile)
  let assert Ok(Nil) =
    simplifile.write_bits("test/_temp/truncated.zip", <<1, 2, 3>>)

  use hostile_result <- promise.await(extract(
    "test/_temp/hostile.zip",
    "test/_temp/hostile",
  ))
  let assert Error(error.Archive(error.UnsafeArchivePath("../escape.txt"))) =
    hostile_result
  use truncated_result <- promise.await(extract(
    "test/_temp/truncated.zip",
    "test/_temp/truncated",
  ))
  let assert Error(error.Archive(error.InvalidZipArchive(_))) = truncated_result
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

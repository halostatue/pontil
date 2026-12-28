import gleam/bit_array
import gleam/int
import gleam/javascript/promise
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import pontil/artifact/error.{type PontilArtifactError}
import pontil/artifact/internal/archive
import pontil/artifact/internal/zip
import pontil/artifact/test_support
import simplifile

fn collect(
  source: archive.Archive,
  chunks: List(BitArray),
) -> promise.Promise(Result(List(BitArray), PontilArtifactError)) {
  use item <- promise.await(archive.next(source))
  case item {
    Error(error) -> promise.resolve(Error(error))
    Ok(None) -> promise.resolve(Ok(list.reverse(chunks)))
    Ok(Some(#(bytes, source))) -> collect(source, [bytes, ..chunks])
  }
}

pub fn emits_zip64_end_records_at_field_boundaries_test() {
  let classic = archive.end_records(1, 10, 20)
  assert 1 == list.length(classic)
  let assert [<<0x06054B50:little-size(32), _:bits>>] = classic

  let zip64 = archive.end_records(0xFFFF, 10, 20)
  let assert [
    <<0x06064B50:little-size(32), _:bits>>,
    <<0x07064B50:little-size(32), _:bits>>,
    <<0x06054B50:little-size(32), _:bits>>,
  ] = zip64
}

pub fn emits_zip64_entry_records_at_field_boundaries_test() {
  let #(local, descriptor, central) =
    archive.zip64_entry_records(0x1_0000_0000, 0x1_0000_0001, 0x1_0000_0002)
  assert Ok(0x04034B50) == u32(local, 0)
  assert Ok(0xFFFFFFFF) == u32(local, 18)
  assert Ok(0xFFFFFFFF) == u32(local, 22)
  assert Ok(0x08074B50) == u32(descriptor, 0)
  assert Ok(1) == u32(descriptor, 8)
  assert Ok(1) == u32(descriptor, 12)
  assert Ok(0) == u32(descriptor, 16)
  assert Ok(1) == u32(descriptor, 20)
  assert Ok(0x02014B50) == u32(central, 0)
  assert Ok(0xFFFFFFFF) == u32(central, 20)
  assert Ok(0xFFFFFFFF) == u32(central, 24)
  assert Ok(0xFFFFFFFF) == u32(central, 42)
}

pub fn writes_utf8_entry_names_and_extracts_them_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/input")
  let entry_name = "café-東京.txt"
  let contents = "unicode names"
  let assert Ok(Nil) =
    simplifile.write("test/_temp/input/" <> entry_name, contents)
  let assert Ok(source) = archive.open([entry_name], "test/_temp/input", 0)
  use result <- promise.await(collect(source, []))
  let assert Ok(chunks) = result
  let bytes = bit_array.concat(chunks)

  let name_size = bit_array.byte_size(bit_array.from_string(entry_name))
  let content_size = bit_array.byte_size(bit_array.from_string(contents))
  let central_offset = 30 + name_size + content_size + 16
  assert Ok(0x0808) == u16(bytes, 6)
  assert Ok(0x0808) == u16(bytes, central_offset + 8)

  let path = "test/_temp/unicode.zip"
  let assert Ok(Nil) = simplifile.write_bits(path, bytes)
  let assert Ok(Nil) =
    simplifile.create_directory_all("test/_temp/unzip-unicode")
  assert 0 == test_support.extract_zip(path, "test/_temp/unzip-unicode")
  assert Ok(contents)
    == simplifile.read("test/_temp/unzip-unicode/" <> entry_name)

  use extracted <- promise.await(zip.extract_bytes(
    bytes,
    "test/_temp/gleam-unicode",
  ))
  assert Ok(Nil) == extracted
  assert Ok(contents)
    == simplifile.read("test/_temp/gleam-unicode/" <> entry_name)
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn includes_empty_and_populated_directories_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.create_directory_all("test/_temp/input/empty")
  let assert Ok(Nil) =
    simplifile.create_directory_all("test/_temp/input/nested")
  let assert Ok(Nil) =
    simplifile.write("test/_temp/input/nested/file.txt", "contents")

  let assert Ok(source) =
    archive.open(["empty", "nested/file.txt"], "test/_temp/input", 0)
  use result <- promise.await(collect(source, []))
  let assert Ok(chunks) = result
  let bytes = bit_array.concat(chunks)
  let path = "test/_temp/directories.zip"
  let assert Ok(Nil) = simplifile.write_bits(path, bytes)
  assert 0 == test_support.test_zip(path)

  use extracted <- promise.await(zip.extract_bytes(
    bytes,
    "test/_temp/unzip-directories",
  ))
  assert Ok(Nil) == extracted
  assert Ok(True)
    == simplifile.is_directory("test/_temp/unzip-directories/empty")
  assert Ok(True)
    == simplifile.is_directory("test/_temp/unzip-directories/nested")
  assert Ok("contents")
    == simplifile.read("test/_temp/unzip-directories/nested/file.txt")
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn windows_absolute_paths_use_archive_relative_names_test() {
  assert Ok("artifact/file.txt")
    == archive.relative_name("C:\\work\\artifact\\file.txt", "C:\\work")
  assert Ok("file.txt")
    == archive.relative_name("C:\\work\\file.txt", "C:\\work")
  assert Ok("file.txt")
    == archive.relative_name("C:\\work\\file.txt", "C:\\work\\")
  assert Ok("file.txt")
    == archive.relative_name("\\\\server\\share\\file.txt", "\\\\server\\share")
  let assert Error(error.Validation(error.InvalidFilePath("D:\\work\\file.txt"))) =
    archive.relative_name("D:\\work\\file.txt", "C:\\work")
}

pub fn rejects_invalid_upload_specifications_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) = simplifile.write("test/_temp/file.txt", "content")
  let assert Error(_) = archive.open(["file.txt"], "test/_temp/file.txt", 6)
  let assert Error(_) = archive.open(["file.txt"], "test/_temp/other", 6)
  let assert Error(_) = archive.open(["missing"], "test/_temp", 6)
  let assert Error(_) = archive.open(["file.txt"], "test/_temp", -1)
  let assert Error(_) = archive.open(["file.txt"], "test/_temp", 10)
  test_support.delete_temp_directory()
}

pub fn streams_file_larger_than_upload_chunk_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let contents = string.repeat("a", 8_388_609)
  let assert Ok(Nil) = simplifile.write("test/_temp/large.bin", contents)
  let assert Ok(source) = archive.open(["large.bin"], "test/_temp", 0)
  use result <- promise.await(collect(source, []))
  let assert Ok(chunks) = result
  assert list.any(chunks, fn(chunk) { bit_array.byte_size(chunk) == 8_388_608 })
  assert list.length(chunks) > 4
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

pub fn streams_store_and_deflate_archives_test() {
  let assert Ok(Nil) = test_support.reset_temp_directory()
  let assert Ok(Nil) =
    simplifile.create_directory_all("test/_temp/input/nested")
  let assert Ok(Nil) = simplifile.write("test/_temp/input/one.txt", "one")
  let assert Ok(Nil) =
    simplifile.write("test/_temp/input/nested/two.txt", "two")

  use _ <- promise.await(test_levels([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]))
  test_support.delete_temp_directory()
  promise.resolve(Nil)
}

fn test_levels(levels: List(Int)) {
  case levels {
    [] -> promise.resolve(Nil)
    [level, ..rest] -> {
      use _ <- promise.await(test_level(level, "level-" <> int.to_string(level)))
      test_levels(rest)
    }
  }
}

fn u16(bits: BitArray, offset: Int) -> Result(Int, Nil) {
  use value <- result.try(bit_array.slice(bits, at: offset, take: 2))
  case value {
    <<value:little-unsigned-size(16)>> -> Ok(value)
    _ -> Error(Nil)
  }
}

fn u32(bits: BitArray, offset: Int) -> Result(Int, Nil) {
  use value <- result.try(bit_array.slice(bits, at: offset, take: 4))
  case value {
    <<value:little-unsigned-size(32)>> -> Ok(value)
    _ -> Error(Nil)
  }
}

fn test_level(level: Int, directory: String) {
  let assert Ok(source) =
    archive.open(["one.txt", "nested/two.txt"], "test/_temp/input", level)
  use result <- promise.await(collect(source, []))
  let assert Ok(chunks) = result
  let bytes = bit_array.concat(chunks)
  let path = "test/_temp/" <> directory <> ".zip"
  let assert Ok(Nil) = simplifile.write_bits(path, bytes)
  assert 0 == test_support.test_zip(path)
  use extracted <- promise.await(zip.extract_bytes(
    bytes,
    "test/_temp/" <> directory,
  ))
  assert Ok(Nil) == extracted
  assert Ok("one") == simplifile.read("test/_temp/" <> directory <> "/one.txt")
  assert Ok("two")
    == simplifile.read("test/_temp/" <> directory <> "/nested/two.txt")
  promise.resolve(Nil)
}

//// Streaming ZIP archive generation.

import filepath
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import io_stream
import io_stream/error as stream_error
import pontil
import pontil/artifact/error.{type PontilArtifactError}
import pontil/artifact/internal/path as path_utils
import pontil/artifact/internal/settings
import simplifile

const local_signature = 0x04034B50

const descriptor_signature = 0x08074B50

const central_signature = 0x02014B50

const eocd_signature = 0x06054B50

const general_purpose_flags = 0x0808

const zip64_extra_id = 0x0001

const zip64_eocd_signature = 0x06064B50

const zip64_locator_signature = 0x07064B50

const max_u16 = 0xFFFF

const max_u32 = 0xFFFFFFFF

pub opaque type Archive {
  Archive(
    files: List(FileSpec),
    current: Option(Current),
    central: List(Central),
    offset: Int,
    level: Int,
    pending: List(BitArray),
    finished: Bool,
  )
}

type FileSpec {
  FileEntry(path: String, name: String, size: Int)
  DirectoryEntry(name: String)
}

type Current {
  Current(
    path: String,
    name: String,
    size: Int,
    reader: io_stream.BinaryReader,
    deflater: Option(Deflater),
    method: Int,
    zip64: Bool,
    local_offset: Int,
    crc: Int,
    compressed_size: Int,
    uncompressed_size: Int,
  )
}

type Central {
  Central(
    name: String,
    method: Int,
    flags: Int,
    zip64: Bool,
    crc: Int,
    compressed_size: Int,
    uncompressed_size: Int,
    local_offset: Int,
  )
}

type Deflater

/// Opens a streaming ZIP archive producer.
pub fn open(
  files: List(String),
  root_directory: String,
  compression_level: Int,
) -> Result(Archive, PontilArtifactError) {
  use <- bool.guard(
    compression_level < 0 || compression_level > 9,
    return: Error(
      error.archive(
        error.InvalidZipArchive(error.InvalidCompressionLevel(compression_level)),
      ),
    ),
  )
  use root <- result.try(path_utils.validate_root_directory(root_directory))
  use specs <- result.try(list.try_map(files, file_spec(_, root)))
  Ok(Archive(
    files: specs,
    current: None,
    central: [],
    offset: 0,
    level: compression_level,
    pending: [],
    finished: False,
  ))
}

/// Produces the next ZIP byte chunk.
pub fn next(
  archive: Archive,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  case archive.pending {
    [bytes, ..pending] ->
      promise.resolve(
        Ok(
          Some(#(
            bytes,
            Archive(
              ..archive,
              pending:,
              offset: archive.offset + bit_array.byte_size(bytes),
            ),
          )),
        ),
      )
    [] -> produce(archive)
  }
}

/// Closes an open source file held by an archive producer.
pub fn close(archive: Archive) -> Nil {
  option.map(archive.current, fn(current) { io_stream.close(current.reader) })

  Nil
}

/// Returns the archive-relative name for a resolved file below a root.
pub fn relative_name(
  path: String,
  root: String,
) -> Result(String, PontilArtifactError) {
  path_utils.relative_name(path, root)
}

/// Builds classic or ZIP64 archive end records for tested boundaries.
pub fn end_records(
  entries: Int,
  central_size: Int,
  central_offset: Int,
) -> List(BitArray) {
  let zip64 =
    entries >= max_u16 || central_size >= max_u32 || central_offset >= max_u32
  case zip64 {
    False -> [eocd(entries, central_size, central_offset)]
    True -> {
      let zip64_offset = central_offset + central_size
      [
        zip64_eocd(entries, central_size, central_offset),
        zip64_locator(zip64_offset),
        eocd(max_u16, max_u32, max_u32),
      ]
    }
  }
}

/// Builds synthetic ZIP64 entry records for boundary tests.
pub fn zip64_entry_records(
  uncompressed_size: Int,
  compressed_size: Int,
  local_offset: Int,
) -> #(BitArray, BitArray, BitArray) {
  let name = "boundary.bin"
  let local =
    local_header(name, 0, general_purpose_flags, True, uncompressed_size)
  let descriptor = data_descriptor(0, compressed_size, uncompressed_size, True)
  let central =
    central_header(Central(
      name:,
      method: 0,
      flags: general_purpose_flags,
      zip64: True,
      crc: 0,
      compressed_size:,
      uncompressed_size:,
      local_offset:,
    ))
  #(local, descriptor, central)
}

fn produce(
  archive: Archive,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  use <- bool.lazy_guard(archive.finished, return: fn() {
    promise.resolve(Ok(None))
  })

  case archive.current, archive.files {
    Some(current), _ -> read_file(archive, current)
    None, [spec, ..files] -> open_entry(archive, spec, files)
    None, [] -> finish_archive(archive)
  }
}

fn open_entry(
  archive: Archive,
  spec: FileSpec,
  files: List(FileSpec),
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  case spec {
    FileEntry(path:, name:, size:) ->
      open_file(archive, path:, name:, size:, files:)
    DirectoryEntry(name:) -> emit_directory(archive, name, files)
  }
}

fn open_file(
  archive: Archive,
  path path: String,
  name name: String,
  size size: Int,
  files files: List(FileSpec),
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  use reader <- pontil.try_sync(
    io_stream.open_read_bin(path)
    |> result.map_error(fn(open_error) {
      error.transfer(error.StreamOpenError(path, open_error))
    }),
  )

  let #(method, deflater) = case archive.level {
    0 -> #(0, None)
    level -> #(8, Some(new_deflater(level)))
  }

  let zip64 = size >= max_u32
  let current =
    Current(
      path:,
      name:,
      size:,
      reader:,
      deflater:,
      method:,
      zip64:,
      local_offset: archive.offset,
      crc: 0,
      compressed_size: 0,
      uncompressed_size: 0,
    )

  let header = local_header(name, method, general_purpose_flags, zip64, size)

  next(Archive(..archive, files:, current: Some(current), pending: [header]))
}

fn emit_directory(
  archive: Archive,
  name: String,
  files: List(FileSpec),
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  let name = directory_entry_name(name)
  let header = local_header(name, 0, 0, False, 0)
  let central =
    Central(
      name:,
      method: 0,
      flags: 0,
      zip64: False,
      crc: 0,
      compressed_size: 0,
      uncompressed_size: 0,
      local_offset: archive.offset,
    )

  next(
    Archive(..archive, files:, central: [central, ..archive.central], pending: [
      header,
    ]),
  )
}

fn read_file(
  archive: Archive,
  current: Current,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  case io_stream.read_bytes(current.reader, settings.upload_chunk_size) {
    Error(stream_error.EndOfFile) -> finish_file(archive, current)
    Error(read_error) ->
      promise.resolve(
        Error(error.transfer(error.StreamError(current.path, read_error))),
      )
    Ok(bytes) -> emit_file_chunk(archive, current, bytes)
  }
}

fn emit_file_chunk(
  archive: Archive,
  current: Current,
  bytes: BitArray,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  let crc = crc32_chunk(bytes, current.crc)
  let uncompressed_size = current.uncompressed_size + bit_array.byte_size(bytes)

  case current.deflater {
    None -> {
      let current =
        Current(
          ..current,
          crc:,
          uncompressed_size:,
          compressed_size: current.compressed_size + bit_array.byte_size(bytes),
        )
      next(Archive(..archive, current: Some(current), pending: [bytes]))
    }
    Some(deflater) -> {
      let compressed =
        deflate_chunk(deflater, bytes, False)
        |> promise.map(decode_compressed)
        |> promise.rescue(fn(_) {
          Error(error.archive(error.InvalidZipArchive(error.DeflateFailed)))
        })
      use compressed <- promise.await(compressed)
      use compressed <- pontil.try_sync(compressed)

      let current =
        Current(
          ..current,
          crc:,
          uncompressed_size:,
          compressed_size: current.compressed_size
            + bit_array.byte_size(compressed),
        )

      next(Archive(..archive, current: Some(current), pending: [compressed]))
    }
  }
}

fn finish_file(
  archive: Archive,
  current: Current,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  let final = case current.deflater {
    None -> promise.resolve(Ok(<<>>))
    Some(deflater) ->
      deflate_chunk(deflater, <<>>, True)
      |> promise.map(decode_compressed)
      |> promise.rescue(fn(_) {
        Error(error.archive(error.InvalidZipArchive(error.DeflateFailed)))
      })
  }
  use final <- promise.await(final)
  use final <- pontil.try_sync(final)

  let _closed = io_stream.close(current.reader)
  let compressed_size = current.compressed_size + bit_array.byte_size(final)
  let zip64 =
    current.zip64
    || compressed_size >= max_u32
    || current.local_offset >= max_u32
  let central =
    Central(
      name: current.name,
      method: current.method,
      flags: general_purpose_flags,
      zip64:,
      crc: current.crc,
      compressed_size:,
      uncompressed_size: current.uncompressed_size,
      local_offset: current.local_offset,
    )

  let descriptor =
    data_descriptor(
      current.crc,
      compressed_size,
      current.uncompressed_size,
      zip64,
    )

  let pending = case bit_array.byte_size(final) {
    0 -> [descriptor]
    _ -> [final, descriptor]
  }

  next(
    Archive(
      ..archive,
      current: None,
      central: [central, ..archive.central],
      pending:,
    ),
  )
}

fn finish_archive(
  archive: Archive,
) -> Promise(Result(Option(#(BitArray, Archive)), PontilArtifactError)) {
  let records = archive.central |> list.reverse |> list.map(central_header)
  let central_size = records |> list.map(bit_array.byte_size) |> int.sum
  let ends = end_records(list.length(records), central_size, archive.offset)
  next(Archive(..archive, pending: list.append(records, ends), finished: True))
}

fn directory_entry_name(name: String) -> String {
  use <- bool.guard(string.ends_with(name, "/"), return: name)
  name <> "/"
}

fn file_spec(
  path: String,
  root: String,
) -> Result(FileSpec, PontilArtifactError) {
  use resolved <- result.try(path_utils.resolve_relative_file(root, path))
  use info <- result.try(
    simplifile.file_info(resolved.absolute)
    |> result.map_error(fn(file_error) {
      error.transfer(error.FileError(path, file_error))
    }),
  )
  let name = case resolved.relative {
    "." -> filepath.base_name(root)
    relative -> relative
  }
  case simplifile.file_info_type(info) {
    simplifile.File ->
      Ok(FileEntry(path: resolved.absolute, name:, size: info.size))
    simplifile.Directory -> Ok(DirectoryEntry(name:))
    _ -> Error(error.transfer(error.FilesNotFoundError([path])))
  }
}

fn local_header(
  name: String,
  method: Int,
  flags: Int,
  zip64: Bool,
  size: Int,
) -> BitArray {
  let name = bit_array.from_string(name)
  let extra = case zip64 {
    True -> zip64_extra([size, 0])
    False -> <<>>
  }
  let version = case zip64 {
    True -> 45
    False -> 20
  }
  let field = case zip64 {
    True -> max_u32
    False -> 0
  }
  <<
    local_signature:little-size(32),
    version:little-size(16),
    flags:little-size(16),
    method:little-size(16),
    0:little-size(16),
    0:little-size(16),
    0:little-size(32),
    field:little-size(32),
    field:little-size(32),
    bit_array.byte_size(name):little-size(16),
    bit_array.byte_size(extra):little-size(16),
    name:bits,
    extra:bits,
  >>
}

fn data_descriptor(
  crc: Int,
  compressed: Int,
  uncompressed: Int,
  zip64: Bool,
) -> BitArray {
  let sizes = case zip64 {
    True -> bit_array.concat([le64(compressed), le64(uncompressed)])
    False -> <<compressed:little-size(32), uncompressed:little-size(32)>>
  }
  <<descriptor_signature:little-size(32), crc:little-size(32), sizes:bits>>
}

fn central_header(entry: Central) -> BitArray {
  let name = bit_array.from_string(entry.name)
  let extra = case entry.zip64 {
    True ->
      zip64_extra([
        entry.uncompressed_size,
        entry.compressed_size,
        entry.local_offset,
      ])
    False -> <<>>
  }
  let version = case entry.zip64 {
    True -> 45
    False -> 20
  }
  let compressed = case entry.zip64 {
    True -> max_u32
    False -> entry.compressed_size
  }
  let uncompressed = case entry.zip64 {
    True -> max_u32
    False -> entry.uncompressed_size
  }
  let local_offset = case entry.zip64 {
    True -> max_u32
    False -> entry.local_offset
  }
  <<
    central_signature:little-size(32),
    version:little-size(16),
    version:little-size(16),
    entry.flags:little-size(16),
    entry.method:little-size(16),
    0:little-size(16),
    0:little-size(16),
    entry.crc:little-size(32),
    compressed:little-size(32),
    uncompressed:little-size(32),
    bit_array.byte_size(name):little-size(16),
    bit_array.byte_size(extra):little-size(16),
    0:little-size(16),
    0:little-size(16),
    0:little-size(16),
    0:little-size(32),
    local_offset:little-size(32),
    name:bits,
    extra:bits,
  >>
}

fn eocd(entries: Int, central_size: Int, central_offset: Int) -> BitArray {
  <<
    eocd_signature:little-size(32), 0:little-size(16), 0:little-size(16),
    entries:little-size(16), entries:little-size(16),
    central_size:little-size(32), central_offset:little-size(32),
    0:little-size(16),
  >>
}

fn zip64_eocd(
  entries: Int,
  central_size: Int,
  central_offset: Int,
) -> BitArray {
  bit_array.concat([
    <<zip64_eocd_signature:little-size(32)>>,
    le64(44),
    <<
      45:little-size(16),
      45:little-size(16),
      0:little-size(32),
      0:little-size(32),
    >>,
    le64(entries),
    le64(entries),
    le64(central_size),
    le64(central_offset),
  ])
}

fn zip64_locator(record_offset: Int) -> BitArray {
  bit_array.concat([
    <<zip64_locator_signature:little-size(32), 0:little-size(32)>>,
    le64(record_offset),
    <<1:little-size(32)>>,
  ])
}

fn zip64_extra(values: List(Int)) -> BitArray {
  let data = values |> list.map(le64) |> bit_array.concat
  <<
    zip64_extra_id:little-size(16),
    bit_array.byte_size(data):little-size(16),
    data:bits,
  >>
}

fn le64(value: Int) -> BitArray {
  let low = value % 4_294_967_296
  let high = value / 4_294_967_296
  <<low:little-size(32), high:little-size(32)>>
}

fn decode_compressed(encoded: String) -> Result(BitArray, PontilArtifactError) {
  encoded
  |> bit_array.base64_decode
  |> result.replace_error(
    error.archive(error.InvalidZipArchive(error.InvalidDeflateOutput)),
  )
}

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "createDeflater")
fn new_deflater(level: Int) -> Deflater

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "crc32Chunk")
fn crc32_chunk(bytes: BitArray, previous: Int) -> Int

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "deflateChunk")
fn deflate_chunk(
  deflater: Deflater,
  bytes: BitArray,
  final: Bool,
) -> Promise(String)

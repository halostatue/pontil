//// Ranged ZIP metadata and streaming extraction.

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
import pontil
import pontil/artifact/error.{type PontilArtifactError}
import simplifile

const eocd_signature = 0x06054B50

const zip64_eocd_signature = 0x06064B50

const zip64_locator_signature = 0x07064B50

const central_signature = 0x02014B50

const local_signature = 0x04034B50

const zip64_extra_id = 0x0001

/// Reads one exact byte range from an archive.
pub type RangeReader =
  fn(Int, Int) -> Promise(Result(BitArray, PontilArtifactError))

/// ZIP metadata needed by the sequential extractor.
pub opaque type Metadata {
  Metadata(entries: List(Entry))
}

type Entry {
  Entry(
    name: String,
    method: Int,
    flags: Int,
    expected_crc: Int,
    compressed_size: Int,
    uncompressed_size: Int,
    data_offset: Int,
  )
}

/// Mutable-resource state for sequential ZIP extraction.
pub opaque type Extractor {
  Extractor(destination: String, entries: List(Entry), active: Option(Active))
}

type Active {
  Active(
    entry: Entry,
    writer: io_stream.BinaryWriter,
    inflater: Option(Inflater),
    consumed: Int,
    crc: Int,
    uncompressed_size: Int,
  )
}

type Inflater

type Zip64Values {
  Zip64Values(
    uncompressed_size: Option(Int),
    compressed_size: Option(Int),
    local_offset: Option(Int),
  )
}

/// Extracts in-memory fixture bytes through the streaming path.
pub fn extract_bytes(
  bytes: BitArray,
  destination: String,
) -> Promise(Result(Nil, PontilArtifactError)) {
  let read = fn(offset, count) {
    bytes
    |> bit_array.slice(at: offset, take: count)
    |> result.replace_error(
      error.archive(error.InvalidZipArchive(error.InvalidStreamOffset)),
    )
    |> promise.resolve
  }
  use metadata <- promise.try_await(metadata(
    bytes,
    0,
    bit_array.byte_size(bytes),
    read,
  ))
  use extractor <- pontil.try_sync(extractor(metadata, destination))
  use extractor <- promise.try_await(consume(extractor, 0, bytes))
  use extractor <- pontil.try_sync(complete(extractor))
  close(extractor)
  promise.resolve(Ok(Nil))
}

/// Reads and validates ZIP metadata using small byte-range requests.
pub fn metadata(
  tail: BitArray,
  tail_offset: Int,
  total_size: Int,
  read: RangeReader,
) -> Promise(Result(Metadata, PontilArtifactError)) {
  case directory_from_tail(tail, tail_offset) {
    Error(error) -> promise.resolve(Error(error))
    Ok(#(central_offset, entries)) ->
      read_entries(read, central_offset, entries, [])
      |> promise.map(finish_metadata(_, total_size))
  }
}

/// Creates a streaming extractor after all paths have been validated.
pub fn extractor(
  metadata: Metadata,
  destination: String,
) -> Result(Extractor, PontilArtifactError) {
  use entries <- result.try(prepare_entries(metadata.entries, destination, []))
  Ok(Extractor(destination:, entries:, active: None))
}

/// Consumes bytes at an absolute archive offset.
pub fn consume(
  extractor: Extractor,
  offset: Int,
  bytes: BitArray,
) -> Promise(Result(Extractor, PontilArtifactError)) {
  consume_at(extractor, offset, bytes)
}

/// Verifies that every declared ZIP entry was fully consumed.
pub fn complete(
  extractor: Extractor,
) -> Result(Extractor, PontilArtifactError) {
  case extractor.active, extractor.entries {
    None, [] -> Ok(extractor)
    _, _ ->
      Error(error.archive(error.InvalidZipArchive(error.ArchiveEndedEarly)))
  }
}

/// Closes resources after a complete or abandoned extraction.
pub fn close(extractor: Extractor) -> Nil {
  option.map(extractor.active, fn(active) { io_stream.close(active.writer) })
  Nil
}

fn finish_metadata(
  read_result: Result(List(Entry), PontilArtifactError),
  total_size: Int,
) -> Result(Metadata, PontilArtifactError) {
  use entries <- result.try(read_result)
  let entries =
    list.sort(entries, fn(left, right) {
      int.compare(left.data_offset, right.data_offset)
    })
  entries
  |> validate_entry_ranges(total_size)
  |> result.map(Metadata)
}

fn validate_entry_ranges(
  entries: List(Entry),
  total_size: Int,
) -> Result(List(Entry), PontilArtifactError) {
  use _ <- result.try(
    list.try_fold(over: entries, from: 0, with: fn(previous_end, entry) {
      let entry_end = entry.data_offset + entry.compressed_size
      use <- bool.guard(
        entry.data_offset < previous_end || entry_end > total_size,
        return: Error(
          error.archive(error.InvalidZipArchive(error.EntryRangesInvalid)),
        ),
      )
      Ok(entry_end)
    }),
  )
  Ok(entries)
}

fn prepare_entries(
  entries: List(Entry),
  destination: String,
  prepared: List(Entry),
) -> Result(List(Entry), PontilArtifactError) {
  case entries {
    [] -> Ok(list.reverse(prepared))
    [entry, ..rest] -> {
      use path <- result.try(safe_path(destination, entry.name))
      case string.ends_with(entry.name, "/") {
        True -> {
          use _ <- result.try(ensure_directory(path))
          prepare_entries(rest, destination, prepared)
        }
        False -> prepare_entries(rest, destination, [entry, ..prepared])
      }
    }
  }
}

fn directory_from_tail(
  tail: BitArray,
  tail_offset: Int,
) -> Result(#(Int, Int), PontilArtifactError) {
  use index <- result.try(
    find_signature_backwards(tail, bit_array.byte_size(tail) - 22)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.MissingZipStructure(error.EndRecord)),
      ),
    ),
  )
  use entries <- result.try(zip_u16(tail, index + 10, error.EndRecord))
  use offset <- result.try(zip_u32(tail, index + 16, error.EndRecord))
  use <- bool.guard(
    entries != 0xFFFF && offset != 0xFFFFFFFF,
    return: Ok(#(offset, entries)),
  )
  use locator_offset <- result.try(
    u64(tail, index - 12)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.TruncatedZipStructure(error.Zip64Locator)),
      ),
    ),
  )
  use locator_signature <- result.try(zip_u32(
    tail,
    index - 20,
    error.Zip64Locator,
  ))
  use <- bool.guard(
    locator_signature != zip64_locator_signature,
    return: Error(
      error.archive(
        error.InvalidZipArchive(error.MissingZipStructure(error.Zip64Locator)),
      ),
    ),
  )
  let record_index = locator_offset - tail_offset
  use signature <- result.try(zip_u32(tail, record_index, error.Zip64EndRecord))
  use <- bool.guard(
    signature != zip64_eocd_signature,
    return: Error(
      error.archive(
        error.InvalidZipArchive(error.MissingZipStructure(error.Zip64EndRecord)),
      ),
    ),
  )
  use zip64_entries <- result.try(
    u64(tail, record_index + 32)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.TruncatedZipStructure(
          error.Zip64EndRecord,
        )),
      ),
    ),
  )
  use zip64_offset <- result.try(
    u64(tail, record_index + 48)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.TruncatedZipStructure(
          error.Zip64EndRecord,
        )),
      ),
    ),
  )
  Ok(#(zip64_offset, zip64_entries))
}

fn read_entries(
  read: RangeReader,
  offset: Int,
  remaining: Int,
  entries: List(Entry),
) -> Promise(Result(List(Entry), PontilArtifactError)) {
  use <- bool.lazy_guard(remaining == 0, return: fn() {
    promise.resolve(Ok(list.reverse(entries)))
  })
  use header <- promise.try_await(read(offset, 46))
  use signature <- pontil.try_sync(zip_u32(header, 0, error.CentralDirectory))
  use <- bool.lazy_guard(signature != central_signature, return: fn() {
    promise.resolve(
      Error(
        error.archive(
          error.InvalidZipArchive(error.MissingZipStructure(
            error.CentralDirectory,
          )),
        ),
      ),
    )
  })
  use flags <- pontil.try_sync(zip_u16(header, 8, error.CentralDirectory))
  use method <- pontil.try_sync(zip_u16(header, 10, error.CentralDirectory))
  use expected_crc <- pontil.try_sync(zip_u32(
    header,
    16,
    error.CentralDirectory,
  ))
  use compressed32 <- pontil.try_sync(zip_u32(
    header,
    20,
    error.CentralDirectory,
  ))
  use uncompressed32 <- pontil.try_sync(zip_u32(
    header,
    24,
    error.CentralDirectory,
  ))
  use name_length <- pontil.try_sync(zip_u16(header, 28, error.CentralDirectory))
  use extra_length <- pontil.try_sync(zip_u16(
    header,
    30,
    error.CentralDirectory,
  ))
  use comment_length <- pontil.try_sync(zip_u16(
    header,
    32,
    error.CentralDirectory,
  ))
  use local32 <- pontil.try_sync(zip_u32(header, 42, error.CentralDirectory))
  use <- bool.lazy_guard(
    int.bitwise_and(flags, 0x0001) != 0 || int.bitwise_and(flags, 0x0040) != 0,
    return: fn() {
      promise.resolve(
        Error(
          error.archive(error.InvalidZipArchive(error.UnsupportedEncryption)),
        ),
      )
    },
  )
  use variable <- promise.try_await(read(
    offset + 46,
    name_length + extra_length,
  ))
  use name_bits <- pontil.try_sync(
    bit_array.slice(variable, at: 0, take: name_length)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.TruncatedZipStructure(error.EntryName)),
      ),
    ),
  )
  use name <- pontil.try_sync(
    bit_array.to_string(name_bits)
    |> result.replace_error(
      error.archive(error.InvalidZipArchive(error.EntryNameNotUtf8)),
    ),
  )
  use extra <- pontil.try_sync(
    bit_array.slice(variable, at: name_length, take: extra_length)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.TruncatedZipStructure(error.ExtraField)),
      ),
    ),
  )
  use zip64 <- pontil.try_sync(parse_zip64(
    extra,
    uncompressed32 == 0xFFFFFFFF,
    compressed32 == 0xFFFFFFFF,
    local32 == 0xFFFFFFFF,
  ))
  let compressed_size = option.unwrap(zip64.compressed_size, compressed32)
  let uncompressed_size = option.unwrap(zip64.uncompressed_size, uncompressed32)
  let local_offset = option.unwrap(zip64.local_offset, local32)
  use local <- promise.try_await(read(local_offset, 30))
  use found_local_signature <- pontil.try_sync(zip_u32(
    local,
    0,
    error.LocalHeader,
  ))
  use <- bool.lazy_guard(found_local_signature != local_signature, return: fn() {
    promise.resolve(
      Error(
        error.archive(
          error.InvalidZipArchive(error.MissingZipStructure(error.LocalHeader)),
        ),
      ),
    )
  })
  use local_flags <- pontil.try_sync(zip_u16(local, 6, error.LocalHeader))
  use local_method <- pontil.try_sync(zip_u16(local, 8, error.LocalHeader))
  use <- bool.lazy_guard(
    local_flags != flags || local_method != method,
    return: fn() {
      promise.resolve(
        Error(
          error.archive(
            error.InvalidZipArchive(error.InconsistentZipStructure(
              error.LocalHeader,
            )),
          ),
        ),
      )
    },
  )
  use local_name <- pontil.try_sync(zip_u16(local, 26, error.LocalHeader))
  use local_extra <- pontil.try_sync(zip_u16(local, 28, error.LocalHeader))
  let entry =
    Entry(
      name:,
      method:,
      flags:,
      expected_crc:,
      compressed_size:,
      uncompressed_size:,
      data_offset: local_offset + 30 + local_name + local_extra,
    )
  read_entries(
    read,
    offset + 46 + name_length + extra_length + comment_length,
    remaining - 1,
    [entry, ..entries],
  )
}

fn consume_at(
  extractor: Extractor,
  offset: Int,
  bytes: BitArray,
) -> Promise(Result(Extractor, PontilArtifactError)) {
  use <- bool.lazy_guard(bit_array.byte_size(bytes) == 0, return: fn() {
    promise.resolve(Ok(extractor))
  })
  case extractor.active, extractor.entries {
    None, [] -> promise.resolve(Ok(extractor))
    None, [entry, ..entries] -> {
      let end = offset + bit_array.byte_size(bytes)
      use <- bool.lazy_guard(end <= entry.data_offset, return: fn() {
        promise.resolve(Ok(extractor))
      })
      let drop = int.max(entry.data_offset - offset, 0)
      use remaining <- pontil.try_sync(
        bit_array.slice(
          bytes,
          at: drop,
          take: bit_array.byte_size(bytes) - drop,
        )
        |> result.replace_error(
          error.archive(error.InvalidZipArchive(error.InvalidStreamOffset)),
        ),
      )
      use active <- pontil.try_sync(open_entry(extractor.destination, entry))
      consume_at(
        Extractor(..extractor, entries:, active: Some(active)),
        offset + drop,
        remaining,
      )
    }
    Some(active), _ -> consume_active(extractor, active, offset, bytes)
  }
}

fn consume_active(
  extractor: Extractor,
  active: Active,
  offset: Int,
  bytes: BitArray,
) -> Promise(Result(Extractor, PontilArtifactError)) {
  let remaining = active.entry.compressed_size - active.consumed
  let count = int.min(remaining, bit_array.byte_size(bytes))
  use compressed <- pontil.try_sync(
    bit_array.slice(bytes, at: 0, take: count)
    |> result.replace_error(
      error.archive(error.InvalidZipArchive(error.EntryRangesInvalid)),
    ),
  )
  use output <- promise.try_await(decode_entry(
    active,
    compressed,
    count == remaining,
  ))
  use _ <- pontil.try_sync(
    io_stream.write_bytes(active.writer, output)
    |> result.map_error(fn(stream_error) {
      error.transfer(error.StreamError(active.entry.name, stream_error))
    }),
  )
  let active =
    Active(
      ..active,
      consumed: active.consumed + count,
      crc: crc32_chunk(output, active.crc),
      uncompressed_size: active.uncompressed_size + bit_array.byte_size(output),
    )
  let complete = active.consumed == active.entry.compressed_size
  use <- bool.lazy_guard(
    complete
      && {
      active.crc != active.entry.expected_crc
      || active.uncompressed_size != active.entry.uncompressed_size
    },
    return: fn() {
      let _closed = io_stream.close(active.writer)
      promise.resolve(
        Error(
          error.archive(error.InvalidZipArchive(error.EntryIntegrityMismatch)),
        ),
      )
    },
  )
  let #(extractor, active) = case complete {
    True -> {
      let _closed = io_stream.close(active.writer)
      #(Extractor(..extractor, active: None), None)
    }
    False -> #(extractor, Some(active))
  }
  let extractor = Extractor(..extractor, active:)
  use rest <- pontil.try_sync(
    bit_array.slice(bytes, at: count, take: bit_array.byte_size(bytes) - count)
    |> result.replace_error(
      error.archive(error.InvalidZipArchive(error.InvalidStreamRemainder)),
    ),
  )
  consume_at(extractor, offset + count, rest)
}

fn open_entry(
  destination: String,
  entry: Entry,
) -> Result(Active, PontilArtifactError) {
  let path = safe_path(destination, entry.name)
  use path <- result.try(path)
  use _ <- result.try(ensure_directory(filepath.directory_name(path)))
  use writer <- result.try(
    io_stream.open_write_bin(path, False)
    |> result.map_error(fn(open_error) {
      error.transfer(error.StreamOpenError(path, open_error))
    }),
  )
  let inflater = case entry.method {
    0 -> Ok(None)
    8 -> Ok(Some(new_inflater()))
    method -> Error(error.archive(error.UnsupportedZipCompression(method)))
  }
  use inflater <- result.try(inflater)
  Ok(Active(
    entry:,
    writer:,
    inflater:,
    consumed: 0,
    crc: 0,
    uncompressed_size: 0,
  ))
}

fn decode_entry(
  active: Active,
  bytes: BitArray,
  final: Bool,
) -> Promise(Result(BitArray, PontilArtifactError)) {
  case active.inflater {
    None -> promise.resolve(Ok(bytes))
    Some(inflater) ->
      inflate_chunk(inflater, bytes, final)
      |> promise.map(fn(encoded) {
        bit_array.base64_decode(encoded)
        |> result.replace_error(
          error.archive(error.InvalidZipArchive(error.InvalidDeflateOutput)),
        )
      })
      |> promise.rescue(fn(_) {
        Error(error.archive(error.InvalidZipArchive(error.DeflateFailed)))
      })
  }
}

fn ensure_directory(path: String) -> Result(Nil, PontilArtifactError) {
  case simplifile.create_directory_all(path) {
    Error(simplifile.Eexist) | Ok(Nil) -> Ok(Nil)
    Error(file_error) ->
      Error(error.transfer(error.FileError(path, file_error)))
  }
}

fn safe_path(
  destination: String,
  name: String,
) -> Result(String, PontilArtifactError) {
  let segments = filepath.split_windows(name)
  use <- bool.guard(
    filepath.is_absolute(name)
      || is_windows_absolute(segments)
      || list.contains(segments, "..")
      || list.contains(segments, "/")
      || list.contains(segments, "\\"),
    return: Error(error.archive(error.UnsafeArchivePath(name))),
  )
  let path = filepath.join(destination, name)
  use root <- result.try(
    simplifile.resolve(destination)
    |> result.replace_error(error.archive(error.UnsafeArchivePath(name))),
  )
  use resolved <- result.try(
    simplifile.resolve(path)
    |> result.replace_error(error.archive(error.UnsafeArchivePath(name))),
  )
  use <- bool.guard(
    resolved != root && !string.starts_with(resolved, root <> "/"),
    return: Error(error.archive(error.UnsafeArchivePath(name))),
  )
  use _ <- result.try(reject_symlink_components(root, resolved, name))
  Ok(resolved)
}

fn is_windows_absolute(segments: List(String)) -> Bool {
  case segments {
    [drive, ..] -> string.length(drive) == 3 && string.ends_with(drive, ":/")
    _ -> False
  }
}

fn reject_symlink_components(
  root: String,
  path: String,
  name: String,
) -> Result(Nil, PontilArtifactError) {
  let relative =
    path
    |> string.drop_start(string.length(root))
    |> filepath.split_windows
    |> list.filter(fn(segment) { segment != "" })
  check_symlink_components(root, relative, name)
}

fn check_symlink_components(
  parent: String,
  segments: List(String),
  name: String,
) -> Result(Nil, PontilArtifactError) {
  case segments {
    [] -> Ok(Nil)
    [segment, ..rest] -> {
      let path = filepath.join(parent, segment)
      case simplifile.link_info(path) {
        Error(simplifile.Enoent) -> Ok(Nil)
        Error(file_error) ->
          Error(error.transfer(error.FileError(path, file_error)))
        Ok(info) ->
          case simplifile.file_info_type(info) {
            simplifile.Symlink ->
              Error(error.archive(error.UnsafeArchivePath(name)))
            _ -> check_symlink_components(path, rest, name)
          }
      }
    }
  }
}

fn parse_zip64(
  extra: BitArray,
  need_uncompressed: Bool,
  need_compressed: Bool,
  need_offset: Bool,
) -> Result(Zip64Values, PontilArtifactError) {
  use <- bool.guard(
    !{ need_uncompressed || need_compressed || need_offset },
    return: Ok(Zip64Values(None, None, None)),
  )
  use field <- result.try(
    find_extra(extra, 0, zip64_extra_id)
    |> result.replace_error(
      error.archive(
        error.InvalidZipArchive(error.MissingZipStructure(error.Zip64ExtraField)),
      ),
    ),
  )
  read_zip64_values(field, need_uncompressed, need_compressed, need_offset)
}

fn find_extra(
  extra: BitArray,
  offset: Int,
  wanted: Int,
) -> Result(BitArray, Nil) {
  use id <- result.try(u16(extra, offset))
  use size <- result.try(u16(extra, offset + 2))
  use field <- result.try(bit_array.slice(extra, at: offset + 4, take: size))
  use <- bool.guard(id == wanted, return: Ok(field))
  find_extra(extra, offset + 4 + size, wanted)
}

fn read_zip64_values(
  field: BitArray,
  need_uncompressed: Bool,
  need_compressed: Bool,
  need_offset: Bool,
) -> Result(Zip64Values, PontilArtifactError) {
  use #(uncompressed, offset) <- result.try(read_zip64_value(
    field,
    0,
    need_uncompressed,
  ))
  use #(compressed, offset) <- result.try(read_zip64_value(
    field,
    offset,
    need_compressed,
  ))
  use #(local_offset, _) <- result.try(read_zip64_value(
    field,
    offset,
    need_offset,
  ))
  Ok(Zip64Values(uncompressed, compressed, local_offset))
}

fn read_zip64_value(
  field: BitArray,
  offset: Int,
  needed: Bool,
) -> Result(#(Option(Int), Int), PontilArtifactError) {
  use <- bool.guard(!needed, return: Ok(#(None, offset)))
  field
  |> u64(offset)
  |> result.map(fn(value) { #(Some(value), offset + 8) })
  |> result.replace_error(
    error.archive(
      error.InvalidZipArchive(error.TruncatedZipStructure(error.Zip64ExtraField)),
    ),
  )
}

fn find_signature_backwards(bits: BitArray, offset: Int) -> Result(Int, Nil) {
  use <- bool.guard(offset < 0, return: Error(Nil))
  case u32(bits, offset) {
    Ok(value) if value == eocd_signature -> Ok(offset)
    _ -> find_signature_backwards(bits, offset - 1)
  }
}

fn zip_u16(
  bits: BitArray,
  offset: Int,
  section: error.ZipStructure,
) -> Result(Int, PontilArtifactError) {
  u16(bits, offset)
  |> result.replace_error(
    error.archive(error.InvalidZipArchive(error.TruncatedZipStructure(section))),
  )
}

fn zip_u32(
  bits: BitArray,
  offset: Int,
  section: error.ZipStructure,
) -> Result(Int, PontilArtifactError) {
  u32(bits, offset)
  |> result.replace_error(
    error.archive(error.InvalidZipArchive(error.TruncatedZipStructure(section))),
  )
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

fn u64(bits: BitArray, offset: Int) -> Result(Int, Nil) {
  use low <- result.try(u32(bits, offset))
  use high <- result.try(u32(bits, offset + 4))
  Ok(low + high * 4_294_967_296)
}

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "createInflater")
fn new_inflater() -> Inflater

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "crc32Chunk")
fn crc32_chunk(bytes: BitArray, previous: Int) -> Int

@external(javascript, "./pontil_artifact_zip_ffi.mjs", "inflateChunk")
fn inflate_chunk(
  inflater: Inflater,
  bytes: BitArray,
  final: Bool,
) -> Promise(String)

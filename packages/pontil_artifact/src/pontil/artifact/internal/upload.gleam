//// Raw artifact upload flow.

import filepath
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/duration
import gleam/time/timestamp
import io_stream
import io_stream/error as stream_error
import pontil
import pontil/artifact/client.{type Client}
import pontil/artifact/error.{
  type PontilArtifactError, FileError, FilesNotFoundError,
  SkipArchiveRequiresSingleFile, StreamError, StreamOpenError, UploadStalled,
  UploadTaskRejected,
}
import pontil/artifact/internal/archive
import pontil/artifact/internal/blob
import pontil/artifact/internal/path as path_utils
import pontil/artifact/internal/settings
import pontil/artifact/internal/twirp
import pontil/artifact/internal/util
import pontil/artifact/internal/validation
import pontil/promise_pool
import simplifile

/// The result of uploading raw artifact content.
pub type Uploaded {
  Uploaded(id: Int, size: Int, digest: String)
}

type UploadState {
  UploadState(index: Int, size: Int, hasher: crypto.Hasher)
}

type UploadItem {
  UploadItem(index: Int, bytes: BitArray)
}

/// Uploads exactly one file without creating a ZIP archive.
pub fn raw(
  client: Client,
  files: List(String),
  root_directory: String,
  retention_days: Option(Int),
) -> Promise(Result(Uploaded, PontilArtifactError)) {
  case files {
    [] -> promise.resolve(Error(error.transfer(FilesNotFoundError([]))))
    [file] -> upload_file(client, file, root_directory, retention_days)
    files ->
      promise.resolve(
        Error(error.transfer(SkipArchiveRequiresSingleFile(list.length(files)))),
      )
  }
}

/// Uploads files as a streaming ZIP archive.
pub fn archived(
  client: Client,
  name: String,
  files: List(String),
  root_directory: String,
  retention_days: Option(Int),
  compression_level: Option(Int),
) -> Promise(Result(Uploaded, PontilArtifactError)) {
  use <- bool.lazy_guard(list.is_empty(files), return: fn() {
    promise.resolve(Error(error.transfer(FilesNotFoundError([]))))
  })
  use _ <- pontil.try_sync(validation.artifact_name(name))
  use upload_settings <- pontil.try_sync(settings.upload_settings())
  use source <- pontil.try_sync(archive.open(
    files,
    root_directory,
    option.unwrap(compression_level, settings.default_compression_level),
  ))
  use ids <- pontil.try_sync(util.backend_ids())
  use created <- promise.try_await(twirp.create_artifact(
    client,
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name:,
      expires_at: expiration(retention_days),
      version: 7,
      mime_type: Some("application/zip"),
    ),
  ))
  use uploaded <- promise.try_await(chunks(
    client,
    created.signed_upload_url,
    "application/zip",
    upload_settings,
    from: source,
    next: archive.next,
    release: archive.close,
  ))
  let digest = "sha256:" <> uploaded.1
  use finalized <- promise.try_await(twirp.finalize_artifact(
    client,
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name:,
      size: uploaded.0,
      hash: Some(digest),
    ),
  ))
  promise.resolve(
    Ok(Uploaded(id: finalized.artifact_id, size: uploaded.0, digest: uploaded.1)),
  )
}

/// Uploads bytes from an asynchronous serial chunk producer.
pub fn chunks(
  client: Client,
  url: String,
  content_type: String,
  upload_settings: settings.UploadSettings,
  from initial: source,
  next next_source: fn(source) ->
    Promise(Result(Option(#(BitArray, source)), PontilArtifactError)),
  release release_source: fn(source) -> Nil,
) -> Promise(Result(#(Int, String), PontilArtifactError)) {
  pontil.info("Beginning upload of artifact content to blob storage")
  let pool =
    promise_pool.new(upload_settings.concurrency)
    |> promise_pool.progress_timeout(
      after: upload_settings.timeout_ms,
      error: error.transfer(UploadStalled),
    )
    |> promise_pool.on_progress(
      from: 0,
      with: fn(uploaded, _, block: blob.Block) {
        let uploaded = uploaded + block.size
        pontil.info("Uploaded bytes " <> int.to_string(uploaded))
        uploaded
      },
    )
    |> promise_pool.map_rejection(with: rejected_task)

  use done <- promise.try_await(
    promise_pool.dispatch_scoped(
      pool,
      from: #(
        initial,
        UploadState(index: 0, size: 0, hasher: crypto.new_hasher(crypto.Sha256)),
      ),
      next: next_upload_chunk(next_source, _),
      with: fn(item) { blob.put_block(client, url, item.index, item.bytes) },
      release: fn(state) { release_source(state.0) },
    ),
  )
  let #(#(_, state), _, blocks) = done
  use _ <- promise.try_await(blob.commit_blocks(
    client,
    url,
    blocks,
    content_type,
  ))
  pontil.info("Finished uploading artifact content to blob storage!")

  let digest =
    state.hasher
    |> crypto.digest
    |> bit_array.base16_encode
    |> string.lowercase
  pontil.info("SHA256 digest of uploaded artifact is " <> digest)
  case state.size {
    0 ->
      pontil.warning(
        "No data was uploaded to blob storage. Reported upload byte count is 0.",
      )
    _ -> Nil
  }
  promise.resolve(Ok(#(state.size, digest)))
}

fn upload_file(
  client: Client,
  file: String,
  root_directory: String,
  retention_days: Option(Int),
) -> Promise(Result(Uploaded, PontilArtifactError)) {
  use root <- pontil.try_sync(path_utils.validate_root_directory(root_directory))
  use resolved <- pontil.try_sync(path_utils.resolve_relative_file(root, file))
  use exists <- pontil.try_sync(
    simplifile.is_file(resolved.absolute)
    |> result.map_error(fn(file_error) {
      error.transfer(FileError(file, file_error))
    }),
  )
  use <- bool.lazy_guard(!exists, return: fn() {
    promise.resolve(Error(error.transfer(FilesNotFoundError([file]))))
  })

  let name = filepath.base_name(resolved.relative)
  use _ <- pontil.try_sync(validation.artifact_name(name))
  use upload_settings <- pontil.try_sync(settings.upload_settings())
  use ids <- pontil.try_sync(util.backend_ids())
  let content_type = util.mime_for_path(file)
  let expires_at = expiration(retention_days)
  use created <- promise.try_await(twirp.create_artifact(
    client,
    twirp.CreateArtifactRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name:,
      expires_at:,
      version: 7,
      mime_type: Some(content_type),
    ),
  ))

  use uploaded <- promise.try_await(upload_content(
    client,
    file,
    resolved.absolute,
    created.signed_upload_url,
    content_type,
    upload_settings,
  ))
  let digest = "sha256:" <> uploaded.1
  use finalized <- promise.try_await(twirp.finalize_artifact(
    client,
    twirp.FinalizeArtifactRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name:,
      size: uploaded.0,
      hash: Some(digest),
    ),
  ))
  promise.resolve(
    Ok(Uploaded(id: finalized.artifact_id, size: uploaded.0, digest: uploaded.1)),
  )
}

fn upload_content(
  client: Client,
  file: String,
  path: String,
  url: String,
  content_type: String,
  upload_settings: settings.UploadSettings,
) -> Promise(Result(#(Int, String), PontilArtifactError)) {
  use reader <- pontil.try_sync(
    io_stream.open_read_bin(path)
    |> result.map_error(fn(open_error) {
      error.transfer(StreamOpenError(file, open_error))
    }),
  )
  chunks(
    client,
    url,
    content_type,
    upload_settings,
    from: reader,
    next: fn(reader) {
      read_file_chunk(reader, file, upload_settings.chunk_size)
    },
    release: fn(reader) {
      let _closed = io_stream.close(reader)
      Nil
    },
  )
}

fn next_upload_chunk(
  next_source: fn(source) ->
    Promise(Result(Option(#(BitArray, source)), PontilArtifactError)),
  state: #(source, UploadState),
) -> Promise(
  Result(Option(#(UploadItem, #(source, UploadState))), PontilArtifactError),
) {
  let #(source, upload) = state
  use item <- promise.try_await(next_source(source))
  case item {
    None -> promise.resolve(Ok(None))
    Some(#(bytes, source)) -> {
      let size = bit_array.byte_size(bytes)
      let next =
        UploadState(
          index: upload.index + 1,
          size: upload.size + size,
          hasher: crypto.hash_chunk(upload.hasher, bytes),
        )
      promise.resolve(
        Ok(Some(#(UploadItem(index: upload.index, bytes:), #(source, next)))),
      )
    }
  }
}

fn read_file_chunk(
  reader: io_stream.BinaryReader,
  file: String,
  chunk_size: Int,
) -> Promise(
  Result(Option(#(BitArray, io_stream.BinaryReader)), PontilArtifactError),
) {
  case io_stream.read_bytes(reader, chunk_size) {
    Error(stream_error.EndOfFile) -> promise.resolve(Ok(None))
    Error(read_error) ->
      promise.resolve(Error(error.transfer(StreamError(file, read_error))))
    Ok(bytes) -> promise.resolve(Ok(Some(#(bytes, reader))))
  }
}

fn expiration(retention_days: Option(Int)) -> Option(String) {
  case retention_days {
    None | Some(0) -> None
    Some(days) -> {
      timestamp.system_time()
      |> timestamp.add(duration.seconds(days * 86_400))
      |> timestamp.to_rfc3339(calendar.utc_offset)
      |> Some
    }
  }
}

fn rejected_task(reason: Dynamic) -> PontilArtifactError {
  let decoder = {
    use message <- decode.optional_field(
      "message",
      "unknown rejection",
      decode.string,
    )
    decode.success(message)
  }
  let message =
    decode.run(reason, decoder) |> result.unwrap("unknown rejection")
  error.transfer(UploadTaskRejected(message))
}

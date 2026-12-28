//// Streamed artifact download and extraction.

import filepath
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/fetch
import gleam/http.{Get}
import gleam/http/request
import gleam/http/response.{type Response}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gluri
import io_stream
import io_stream/error as stream_error
import pontil
import pontil/artifact/client.{type Client, Client}
import pontil/artifact/error.{
  type PontilArtifactError, DownloadStalled, FetchError, FileError,
  InvalidBlobUrl, InvalidContentRange, MissingBlobEtag, RetryExhausted,
  StreamError, StreamOpenError, UnexpectedStatus,
}
import pontil/artifact/internal/settings
import pontil/artifact/internal/twirp
import pontil/artifact/internal/util
import pontil/artifact/internal/zip
import pontil/artifact/types
import pontil/promise_pool
import simplifile

/// Completed artifact download information.
pub type Downloaded {
  Downloaded(
    download_path: String,
    digest: String,
    artifact_digest: Option(String),
  )
}

type StreamState {
  StreamState(size: Int, hasher: crypto.Hasher)
}

pub type ChunkEvent {
  Chunk(Result(Option(BitArray), fetch.FetchError))
  ChunkTimeout
}

type Probe {
  Probe(
    response: Response(BitArray),
    bytes: BitArray,
    offset: Int,
    total_size: Int,
    etag: Option(String),
  )
}

type Partial {
  Partial(path: String, stable: Option(String))
}

type ZipState {
  ZipState(offset: Int, hasher: crypto.Hasher, extractor: zip.Extractor)
}

/// Downloads one artifact selected by ID or name.
pub fn artifact(
  client: Client,
  selector: types.ArtifactSelector,
  download_path: Option(String),
  skip_extraction: Bool,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  use selected <- promise.try_await(resolve_artifact(client, selector))
  use signed <- promise.try_await(twirp.get_signed_artifact_url(
    client,
    twirp.GetSignedArtifactUrlRequest(
      workflow_run_backend_id: selected.workflow_run_backend_id,
      workflow_job_run_backend_id: selected.workflow_job_run_backend_id,
      name: selected.name,
    ),
  ))
  use downloaded <- promise.try_await(from_url_for(
    client,
    signed.signed_url,
    download_path,
    skip_extraction,
    "twirp:" <> int.to_string(selected.database_id),
  ))
  promise.resolve(Ok(Downloaded(..downloaded, artifact_digest: selected.digest)))
}

/// Downloads an artifact from an already resolved blob URL.
pub fn from_url(
  client: Client,
  url: String,
  download_path: Option(String),
  skip_extraction: Bool,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  from_url_for(client, url, download_path, skip_extraction, "url:" <> url)
}

/// Downloads a blob URL with a stable identity for partial-download state.
pub fn from_url_for(
  client: Client,
  url: String,
  download_path: Option(String),
  skip_extraction: Bool,
  identity: String,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  use directory <- pontil.try_sync(prepare_directory(download_path))
  use probe <- promise.try_await(probe_blob(client, url))
  case is_zip(url, probe.response), skip_extraction {
    True, False -> {
      use etag <- pontil.try_sync(require_etag(probe.etag))
      let read = range_reader(client, url, Some(etag))
      use metadata <- promise.try_await(zip.metadata(
        probe.bytes,
        probe.offset,
        probe.total_size,
        read,
      ))
      use extractor <- pontil.try_sync(zip.extractor(metadata, directory))
      stream_zip(
        client,
        url,
        directory,
        Some(etag),
        ZipState(
          offset: 0,
          hasher: crypto.new_hasher(crypto.Sha256),
          extractor:,
        ),
        1,
      )
    }
    _, _ ->
      download_attempt(
        client,
        url,
        directory,
        skip_extraction,
        probe.etag,
        identity,
        1,
      )
  }
}

/// Returns whether a streaming failure can safely resume from its state.
pub fn is_resumable(download_error: PontilArtifactError) -> Bool {
  case download_error {
    error.Transfer(DownloadStalled) -> True
    error.Request(FetchError(_, _, _)) -> True
    error.Request(RetryExhausted(types.BlobService(types.GetBlob), _, _)) ->
      True
    _ -> False
  }
}

/// Requires an ETag before issuing consistent ranged requests.
pub fn require_etag(
  etag: Option(String),
) -> Result(String, PontilArtifactError) {
  option.to_result(etag, error.transfer(MissingBlobEtag))
}

/// Validates a byte-range response body and Content-Range header.
pub fn validate_range_response(
  response: Response(BitArray),
) -> Result(Nil, PontilArtifactError) {
  use <- bool.guard(
    response.status != 206,
    return: Error(
      error.transfer(
        InvalidContentRange(error.UnexpectedContentRangeStatus(response.status)),
      ),
    ),
  )
  use range <- result.try(response_content_range(response))
  use <- bool.guard(
    bit_array.byte_size(response.body) != range.1 - range.0 + 1,
    return: Error(
      error.transfer(
        InvalidContentRange(error.ContentRangeLengthMismatch(
          range.1 - range.0 + 1,
          bit_array.byte_size(response.body),
        )),
      ),
    ),
  )
  Ok(Nil)
}

/// Reads one body chunk using a timer injected by timeout tests.
pub fn read_chunk_with_timer(
  reader: fetch.BodyReader,
  timeout_ms: Int,
  timer: promise_pool.Timer,
) -> Promise(ChunkEvent) {
  let #(timeout, cancel) = timer(timeout_ms)
  promise.race_list([
    fetch.read_chunk(reader) |> promise.map(Chunk),
    timeout |> promise.map(fn(_) { ChunkTimeout }),
  ])
  |> promise.tap(fn(_) { cancel() })
}

fn resolve_artifact(
  client: Client,
  selector: types.ArtifactSelector,
) -> Promise(Result(twirp.Artifact, PontilArtifactError)) {
  use ids <- pontil.try_sync(util.backend_ids())
  let #(name_filter, id_filter) = case selector {
    types.ById(id) -> #(None, Some(id))
    types.ByName(name) -> #(Some(name), None)
  }
  use response <- promise.try_await(twirp.list_artifacts(
    client,
    twirp.ListArtifactsRequest(
      workflow_run_backend_id: ids.workflow_run_backend_id,
      workflow_job_run_backend_id: ids.workflow_job_run_backend_id,
      name_filter:,
      id_filter:,
    ),
  ))

  case newest(response.artifacts) {
    Ok(artifact) -> promise.resolve(Ok(artifact))
    Error(Nil) ->
      promise.resolve(
        Error(error.ArtifactNotFound(
          artifact_lookup(selector),
          error.DownloadArtifact,
        )),
      )
  }
}

fn newest(artifacts: List(twirp.Artifact)) -> Result(twirp.Artifact, Nil) {
  list.max(artifacts, with: fn(left, right) {
    int.compare(left.database_id, right.database_id)
  })
}

fn artifact_lookup(selector: types.ArtifactSelector) -> error.ArtifactLookup {
  case selector {
    types.ById(id) -> error.ById(id)
    types.ByName(name) -> error.ByName(name)
  }
}

fn prepare_directory(
  path: Option(String),
) -> Result(String, PontilArtifactError) {
  use directory <- result.try(case path {
    Some(path) -> Ok(path)
    None -> settings.github_workspace()
  })
  use exists <- result.try(
    simplifile.is_directory(directory)
    |> result.map_error(fn(file_error) {
      error.transfer(FileError(directory, file_error))
    }),
  )
  case exists {
    True -> Ok(directory)
    False ->
      simplifile.create_directory_all(directory)
      |> result.map_error(fn(file_error) {
        error.transfer(FileError(directory, file_error))
      })
      |> result.replace(directory)
  }
}

fn download_attempt(
  client: Client,
  url: String,
  directory: String,
  skip_extraction: Bool,
  etag: Option(String),
  identity: String,
  attempt: Int,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  case claim_partial(directory, identity, etag) {
    Error(claim_error) -> promise.resolve(Error(claim_error))
    Ok(#(partial, resume_offset)) ->
      run_download_attempt(
        client,
        url,
        directory,
        skip_extraction,
        etag,
        partial,
        resume_offset,
        attempt,
      )
  }
}

fn run_download_attempt(
  client: Client,
  url: String,
  directory: String,
  skip_extraction: Bool,
  etag: Option(String),
  partial: Partial,
  resume_offset: Int,
  attempt: Int,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  use result <- promise.await(download_once(
    client,
    url,
    directory,
    skip_extraction,
    etag,
    partial,
    resume_offset,
  ))
  case result {
    Ok(downloaded) -> {
      discard_partial(partial)
      promise.resolve(Ok(downloaded))
    }
    Error(download_error) -> {
      use <- bool.lazy_guard(!is_resumable(download_error), return: fn() {
        preserve_partial(partial)
        promise.resolve(Error(download_error))
      })
      use <- bool.lazy_guard(
        attempt >= settings.download_attempts,
        return: fn() {
          preserve_partial(partial)
          promise.resolve(Error(error.DownloadFailed(attempt, download_error)))
        },
      )
      pontil.debug(
        "Download attempt failed: " <> error.describe_cause(download_error),
      )
      use _ <- promise.await(client.retry.sleep(settings.download_retry_ms))
      case next_resume_offset(partial, etag) {
        Error(offset_error) -> {
          preserve_partial(partial)
          promise.resolve(Error(offset_error))
        }
        Ok(next_offset) ->
          run_download_attempt(
            client,
            url,
            directory,
            skip_extraction,
            etag,
            partial,
            next_offset,
            attempt + 1,
          )
      }
    }
  }
}

fn download_once(
  client: Client,
  url: String,
  directory: String,
  _skip_extraction: Bool,
  etag: Option(String),
  partial: Partial,
  resume_offset: Int,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  let method = types.GetBlob
  let target = types.BlobService(method)
  use req <- pontil.try_sync(
    request.to(url)
    |> result.replace_error(error.request(InvalidBlobUrl(method)))
    |> result.map(request.set_method(_, Get))
    |> result.map(request.set_header(_, "user-agent", client.user_agent))
    |> result.map(fn(req) {
      use <- bool.guard(resume_offset <= 0, return: req)
      request.set_header(
        req,
        "range",
        "bytes=" <> int.to_string(resume_offset) <> "-",
      )
    }),
  )
  let req = case etag {
    Some(etag) -> request.set_header(req, "if-match", etag)
    None -> req
  }
  let once =
    Client(..client, retry: client.Retry(..client.retry, max_attempts: 1))
  use response <- promise.try_await(
    client.dispatch(
      client: once,
      target:,
      request: req,
      to_fetch_request: fetch.to_fetch_request,
      options: client.fetch_options(),
      read: keep_body,
      classify: classify_response(target, req.method, _),
    ),
  )
  use _ <- pontil.try_sync(validate_raw_response(response, resume_offset, etag))

  let append = resume_offset > 0 && response.status == 206
  use digest <- promise.try_await(
    stream_response(response, partial.path, case append {
      True -> resume_offset
      False -> 0
    }),
  )
  let output = filepath.join(directory, response_filename(url, response))
  case move_download(partial.path, output) {
    Ok(Nil) -> promise.resolve(Ok(Downloaded(directory, digest, None)))
    Error(move_error) -> {
      simplifile.delete_file(partial.path)
      |> result.unwrap(Nil)
      promise.resolve(Error(move_error))
    }
  }
}

fn claim_partial(
  directory: String,
  identity: String,
  etag: Option(String),
) -> Result(#(Partial, Int), PontilArtifactError) {
  let stable = partial_path(directory, identity, etag)
  let operation = operation_path(directory, identity, etag)
  case etag {
    None -> {
      simplifile.delete_file(stable) |> result.unwrap(Nil)
      Ok(#(Partial(path: operation, stable: None), 0))
    }
    Some(_) ->
      case simplifile.rename(at: stable, to: operation) {
        Ok(Nil) -> {
          use size <- result.try(partial_size(operation))
          Ok(#(Partial(path: operation, stable: Some(stable)), size))
        }
        Error(simplifile.Enoent) ->
          Ok(#(Partial(path: operation, stable: Some(stable)), 0))
        Error(file_error) ->
          Error(error.transfer(FileError(stable, file_error)))
      }
  }
}

fn next_resume_offset(
  partial: Partial,
  etag: Option(String),
) -> Result(Int, PontilArtifactError) {
  case etag {
    Some(_) -> partial_size(partial.path)
    None -> Ok(0)
  }
}

fn preserve_partial(partial: Partial) -> Nil {
  case partial.stable {
    None -> {
      simplifile.delete_file(partial.path) |> result.unwrap(Nil)
      Nil
    }
    Some(stable) ->
      case partial_size(partial.path) {
        Ok(size) if size > 0 -> {
          simplifile.delete_file(stable) |> result.unwrap(Nil)
          simplifile.rename(at: partial.path, to: stable) |> result.unwrap(Nil)
          Nil
        }
        _ -> {
          simplifile.delete_file(partial.path) |> result.unwrap(Nil)
          Nil
        }
      }
  }
}

fn discard_partial(partial: Partial) -> Nil {
  simplifile.delete_file(partial.path) |> result.unwrap(Nil)
  Nil
}

fn partial_path(
  directory: String,
  identity: String,
  etag: Option(String),
) -> String {
  filepath.join(
    directory,
    ".pontil-artifact-" <> hash_key(identity) <> "-" <> version(etag) <> ".part",
  )
}

fn operation_path(
  directory: String,
  identity: String,
  etag: Option(String),
) -> String {
  filepath.join(
    directory,
    ".pontil-artifact-"
      <> hash_key(identity)
      <> "-"
      <> version(etag)
      <> "-"
      <> nonce()
      <> ".part",
  )
}

fn version(etag: Option(String)) -> String {
  case etag {
    Some(etag) -> hash_key(etag)
    None -> "unversioned"
  }
}

fn nonce() -> String {
  crypto.strong_random_bytes(8)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn hash_key(value: String) -> String {
  value
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn validate_raw_response(
  response: Response(fetch.FetchBody),
  resume_offset: Int,
  etag: Option(String),
) -> Result(Nil, PontilArtifactError) {
  case response.status {
    200 -> Ok(Nil)
    206 -> {
      use <- bool.guard(
        resume_offset <= 0,
        return: Error(
          error.transfer(InvalidContentRange(error.UnexpectedPartialResponse)),
        ),
      )
      use range <- result.try(response_content_range(response))
      use <- bool.guard(
        range.0 != resume_offset,
        return: Error(
          error.transfer(
            InvalidContentRange(error.UnexpectedContentRangeStart(
              resume_offset,
              range.0,
            )),
          ),
        ),
      )
      case response.get_header(response, "etag") {
        Ok(response_etag) ->
          case etag {
            Some(expected) if response_etag == expected -> Ok(Nil)
            _ -> Error(error.transfer(MissingBlobEtag))
          }
        Error(Nil) -> Error(error.transfer(MissingBlobEtag))
      }
    }
    status ->
      Error(
        error.request(UnexpectedStatus(
          types.BlobService(types.GetBlob),
          Get,
          status,
          None,
        )),
      )
  }
}

fn partial_size(path: String) -> Result(Int, PontilArtifactError) {
  case simplifile.file_info(path) {
    Ok(info) -> Ok(info.size)
    Error(simplifile.Enoent) -> Ok(0)
    Error(file_error) -> Error(error.transfer(FileError(path, file_error)))
  }
}

fn hash_existing(
  path: String,
  size: Int,
) -> Result(StreamState, PontilArtifactError) {
  use <- bool.guard(
    size == 0,
    return: Ok(StreamState(size: 0, hasher: crypto.new_hasher(crypto.Sha256))),
  )
  use reader <- result.try(
    io_stream.open_read_bin(path)
    |> result.map_error(fn(open_error) {
      error.transfer(StreamOpenError(path, open_error))
    }),
  )
  let hashed =
    hash_reader(
      reader,
      path,
      StreamState(size: 0, hasher: crypto.new_hasher(crypto.Sha256)),
    )
  let _closed = io_stream.close(reader)
  hashed
}

fn hash_reader(
  reader: io_stream.BinaryReader,
  path: String,
  state: StreamState,
) -> Result(StreamState, PontilArtifactError) {
  case io_stream.read_bytes(reader, settings.upload_chunk_size) {
    Error(stream_error.EndOfFile) -> Ok(state)
    Error(read_error) -> Error(error.transfer(StreamError(path, read_error)))
    Ok(bytes) ->
      hash_reader(
        reader,
        path,
        StreamState(
          size: state.size + bit_array.byte_size(bytes),
          hasher: crypto.hash_chunk(state.hasher, bytes),
        ),
      )
  }
}

fn move_download(from: String, to: String) -> Result(Nil, PontilArtifactError) {
  use _ <- result.try(case simplifile.delete_file(to) {
    Ok(Nil) | Error(simplifile.Enoent) -> Ok(Nil)
    Error(file_error) -> Error(error.transfer(FileError(to, file_error)))
  })
  simplifile.rename(at: from, to: to)
  |> result.map_error(fn(file_error) {
    error.transfer(FileError(to, file_error))
  })
}

fn probe_blob(
  client: Client,
  url: String,
) -> Promise(Result(Probe, PontilArtifactError)) {
  use response <- promise.try_await(read_range_response(
    client,
    url,
    "bytes=-" <> int.to_string(settings.zip_tail_size),
    None,
  ))
  let bytes = response.body
  use content_range <- pontil.try_sync(response_content_range(response))
  let etag = response.get_header(response, "etag") |> option.from_result
  promise.resolve(
    Ok(Probe(
      response:,
      bytes:,
      offset: content_range.0,
      total_size: content_range.2,
      etag:,
    )),
  )
}

fn range_reader(
  client: Client,
  url: String,
  etag: Option(String),
) -> zip.RangeReader {
  fn(offset, count) {
    read_range_response(
      client,
      url,
      "bytes="
        <> int.to_string(offset)
        <> "-"
        <> int.to_string(offset + count - 1),
      etag,
    )
    |> promise.map(result.map(_, fn(response) { response.body }))
  }
}

fn read_range_response(
  client: Client,
  url: String,
  range: String,
  etag: Option(String),
) -> Promise(Result(Response(BitArray), PontilArtifactError)) {
  let method = types.GetBlob
  let target = types.BlobService(method)
  use req <- pontil.try_sync(build_blob_request(
    client.user_agent,
    url,
    range,
    etag,
  ))
  use response <- promise.try_await(
    client.dispatch(
      client:,
      target:,
      request: req,
      to_fetch_request: fetch.to_fetch_request,
      options: client.fetch_options(),
      read: fetch.read_bytes_body,
      classify: classify_response(target, req.method, _),
    ),
  )
  use _ <- pontil.try_sync(validate_range_response(response))
  promise.resolve(Ok(response))
}

fn build_blob_request(
  user_agent: String,
  url: String,
  range: String,
  etag: Option(String),
) -> Result(request.Request(String), PontilArtifactError) {
  use req <- result.try(
    request.to(url)
    |> result.replace_error(error.request(InvalidBlobUrl(types.GetBlob))),
  )
  let req =
    req
    |> request.set_method(Get)
    |> request.set_header("user-agent", user_agent)
    |> request.set_header("range", range)
  Ok(case etag {
    Some(etag) -> request.set_header(req, "if-match", etag)
    None -> req
  })
}

fn stream_zip(
  client: Client,
  url: String,
  directory: String,
  etag: Option(String),
  state: ZipState,
  attempt: Int,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  let range = "bytes=" <> int.to_string(state.offset) <> "-"
  use response <- promise.await(send_zip_stream(client, url, range, etag))
  case response {
    Error(download_error) ->
      handle_zip_error(
        client,
        url,
        directory,
        etag,
        state,
        attempt,
        download_error,
      )
    Ok(response) ->
      read_zip_stream(response, state)
      |> promise.await(fn(result) {
        case result {
          Ok(state) -> {
            zip.close(state.extractor)
            let digest =
              state.hasher
              |> crypto.digest
              |> bit_array.base16_encode
              |> string.lowercase
            promise.resolve(
              Ok(Downloaded(directory, "sha256:" <> digest, None)),
            )
          }
          Error(#(state, download_error)) ->
            handle_zip_error(
              client,
              url,
              directory,
              etag,
              state,
              attempt,
              download_error,
            )
        }
      })
  }
}

fn send_zip_stream(
  client: Client,
  url: String,
  range: String,
  etag: Option(String),
) -> Promise(Result(Response(fetch.FetchBody), PontilArtifactError)) {
  let target = types.BlobService(types.GetBlob)
  use req <- pontil.try_sync(build_blob_request(
    client.user_agent,
    url,
    range,
    etag,
  ))
  use response <- promise.try_await(
    client.dispatch(
      client: Client(
        ..client,
        retry: client.Retry(..client.retry, max_attempts: 1),
      ),
      target:,
      request: req,
      to_fetch_request: fetch.to_fetch_request,
      options: client.fetch_options(),
      read: keep_body,
      classify: classify_response(target, req.method, _),
    ),
  )
  use content_range <- pontil.try_sync(response_content_range(response))
  let expected_start = range |> string.drop_start(6)
  use expected_start <- pontil.try_sync(
    expected_start
    |> string.split(on: "-")
    |> list.first
    |> result.try(int.parse)
    |> result.replace_error(
      error.transfer(InvalidContentRange(error.InvalidRequestRange(range))),
    ),
  )
  use <- bool.lazy_guard(content_range.0 != expected_start, return: fn() {
    promise.resolve(
      Error(
        error.transfer(
          InvalidContentRange(error.UnexpectedContentRangeStart(
            expected_start,
            content_range.0,
          )),
        ),
      ),
    )
  })
  use <- bool.lazy_guard(
    response.get_header(response, "etag") != option.to_result(etag, Nil),
    return: fn() { promise.resolve(Error(error.transfer(MissingBlobEtag))) },
  )
  promise.resolve(Ok(response))
}

fn read_zip_stream(
  response: Response(fetch.FetchBody),
  state: ZipState,
) -> Promise(Result(ZipState, #(ZipState, PontilArtifactError))) {
  case fetch.stream_body(response) {
    Error(fetch_error) ->
      promise.resolve(
        Error(#(
          state,
          error.request(FetchError(
            types.BlobService(types.GetBlob),
            Get,
            fetch_error,
          )),
        )),
      )
    Ok(reader) -> read_zip_chunks(reader, state)
  }
}

fn read_zip_chunks(
  reader: fetch.BodyReader,
  state: ZipState,
) -> Promise(Result(ZipState, #(ZipState, PontilArtifactError))) {
  use event <- promise.await(read_chunk(reader))
  case event {
    ChunkTimeout ->
      promise.resolve(Error(#(state, error.transfer(DownloadStalled))))
    Chunk(Error(fetch_error)) ->
      promise.resolve(
        Error(#(
          state,
          error.request(FetchError(
            types.BlobService(types.GetBlob),
            Get,
            fetch_error,
          )),
        )),
      )
    Chunk(Ok(None)) ->
      case zip.complete(state.extractor) {
        Ok(extractor) -> promise.resolve(Ok(ZipState(..state, extractor:)))
        Error(extract_error) -> promise.resolve(Error(#(state, extract_error)))
      }
    Chunk(Ok(Some(bytes))) -> {
      use extracted <- promise.await(zip.consume(
        state.extractor,
        state.offset,
        bytes,
      ))
      case extracted {
        Error(extract_error) -> promise.resolve(Error(#(state, extract_error)))
        Ok(extractor) ->
          read_zip_chunks(
            reader,
            ZipState(
              offset: state.offset + bit_array.byte_size(bytes),
              hasher: crypto.hash_chunk(state.hasher, bytes),
              extractor:,
            ),
          )
      }
    }
  }
}

fn handle_zip_error(
  client: Client,
  url: String,
  directory: String,
  etag: Option(String),
  state: ZipState,
  attempt: Int,
  download_error: PontilArtifactError,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  case is_resumable(download_error) {
    True ->
      retry_zip(client, url, directory, etag, state, attempt, download_error)
    False -> {
      zip.close(state.extractor)
      promise.resolve(Error(download_error))
    }
  }
}

fn retry_zip(
  client: Client,
  url: String,
  directory: String,
  etag: Option(String),
  state: ZipState,
  attempt: Int,
  download_error: PontilArtifactError,
) -> Promise(Result(Downloaded, PontilArtifactError)) {
  use <- bool.lazy_guard(attempt >= settings.download_attempts, return: fn() {
    zip.close(state.extractor)
    promise.resolve(Error(error.DownloadFailed(attempt, download_error)))
  })
  use _ <- promise.await(client.retry.sleep(settings.download_retry_ms))
  stream_zip(client, url, directory, etag, state, attempt + 1)
}

fn response_content_range(
  response: Response(body),
) -> Result(#(Int, Int, Int), PontilArtifactError) {
  use value <- result.try(
    response.get_header(response, "content-range")
    |> result.replace_error(
      error.transfer(InvalidContentRange(error.ContentRangeHeaderMissing)),
    ),
  )
  let parsed = case value |> string.split(on: " ") |> list.last {
    Ok(value) -> string.split(value, on: "/")
    Error(Nil) -> []
  }
  case parsed {
    [range, total] ->
      case string.split(range, on: "-") {
        [start, end] -> {
          use start <- result.try(parse_range_int(start))
          use end <- result.try(parse_range_int(end))
          use total <- result.try(parse_range_int(total))
          use <- bool.guard(
            start < 0 || end < start || total <= end,
            return: Error(
              error.transfer(InvalidContentRange(
                error.ContentRangeValuesInconsistent,
              )),
            ),
          )
          Ok(#(start, end, total))
        }
        _ ->
          Error(
            error.transfer(
              InvalidContentRange(error.ContentRangeHeaderMalformed(range)),
            ),
          )
      }
    _ ->
      Error(
        error.transfer(
          InvalidContentRange(error.ContentRangeHeaderMalformed(value)),
        ),
      )
  }
}

fn parse_range_int(value: String) -> Result(Int, PontilArtifactError) {
  value
  |> int.parse
  |> result.replace_error(
    error.transfer(InvalidContentRange(error.ContentRangeValueMalformed(value))),
  )
}

fn keep_body(
  response: Response(fetch.FetchBody),
) -> Promise(Result(Response(fetch.FetchBody), fetch.FetchError)) {
  promise.resolve(Ok(response))
}

fn classify_response(
  target: types.RequestTarget,
  method: http.Method,
  response: Response(body),
) -> client.Decision(Response(body)) {
  use <- bool.guard(
    response.status >= 200 && response.status < 300,
    return: client.Success(response),
  )
  let status_error = UnexpectedStatus(target, method, response.status, None)
  case client.is_retryable_status(response.status) {
    True -> client.Retryable(status_error, None)
    False -> client.Failure(status_error)
  }
}

fn stream_response(
  response: Response(fetch.FetchBody),
  path: String,
  resume_offset: Int,
) -> Promise(Result(String, PontilArtifactError)) {
  use initial <- pontil.try_sync(hash_existing(path, resume_offset))
  use reader <- pontil.try_sync(
    fetch.stream_body(response)
    |> result.map_error(fn(fetch_error) {
      error.request(FetchError(
        types.BlobService(types.GetBlob),
        Get,
        fetch_error,
      ))
    }),
  )
  use writer <- pontil.try_sync(
    io_stream.open_rw_bin(path, resume_offset == 0)
    |> result.map_error(fn(open_error) {
      error.transfer(StreamOpenError(path, open_error))
    }),
  )
  use _ <- pontil.try_sync(
    io_stream.seek(writer, resume_offset)
    |> result.map_error(fn(stream_error) {
      error.transfer(StreamError(path, stream_error))
    }),
  )
  read_stream(reader, writer, path, initial)
  |> pontil.promise_finally(do: fn() {
    let _closed = io_stream.close(writer)
    Nil
  })
}

fn read_stream(
  reader: fetch.BodyReader,
  writer: io_stream.BinaryChannel,
  path: String,
  state: StreamState,
) -> Promise(Result(String, PontilArtifactError)) {
  use event <- promise.await(read_chunk(reader))
  case event {
    ChunkTimeout -> promise.resolve(Error(error.transfer(DownloadStalled)))
    Chunk(Error(fetch_error)) ->
      promise.resolve(
        Error(
          error.request(FetchError(
            types.BlobService(types.GetBlob),
            Get,
            fetch_error,
          )),
        ),
      )
    Chunk(Ok(None)) -> {
      let digest =
        state.hasher
        |> crypto.digest
        |> bit_array.base16_encode
        |> string.lowercase
      promise.resolve(Ok("sha256:" <> digest))
    }
    Chunk(Ok(Some(bytes))) ->
      case io_stream.write_bytes(writer, bytes) {
        Error(stream_error) ->
          promise.resolve(
            Error(error.transfer(StreamError(path, stream_error))),
          )
        Ok(Nil) ->
          read_stream(
            reader,
            writer,
            path,
            StreamState(
              size: state.size + bit_array.byte_size(bytes),
              hasher: crypto.hash_chunk(state.hasher, bytes),
            ),
          )
      }
  }
}

fn read_chunk(reader: fetch.BodyReader) -> Promise(ChunkEvent) {
  read_chunk_with_timer(
    reader,
    settings.download_chunk_timeout_ms,
    promise_pool.start_timer,
  )
}

fn is_zip(url: String, response: Response(body)) -> Bool {
  let content_type =
    response
    |> response.get_header("content-type")
    |> result.unwrap("")
    |> string.split(on: ";")
    |> list.first
    |> result.unwrap("")
    |> string.trim
    |> string.lowercase
  let zip_type =
    list.contains(
      [
        "application/zip",
        "application/x-zip-compressed",
        "application/zip-compressed",
      ],
      content_type,
    )
  let zip_path = case gluri.parse(url) {
    Ok(uri) -> uri.path |> string.lowercase |> string.ends_with(".zip")
    Error(Nil) -> False
  }
  zip_type || zip_path
}

fn response_filename(
  url: String,
  response: Response(fetch.FetchBody),
) -> String {
  let disposition = response.get_header(response, "content-disposition")
  case disposition {
    Ok(value) ->
      value
      |> disposition_filename
      |> result.unwrap(fallback_filename(url))
    Error(Nil) -> fallback_filename(url)
  }
}

fn disposition_filename(value: String) -> Result(String, Nil) {
  let parts = value |> string.split(on: ";") |> list.map(string.trim)
  let encoded = list.find_map(parts, header_parameter(_, "filename*"))
  let plain = list.find_map(parts, header_parameter(_, "filename"))
  case result.or(encoded, plain) {
    Error(Nil) -> Error(Nil)
    Ok(value) ->
      value
      |> string.trim
      |> trim_quotes
      |> strip_prefix("UTF-8''")
      |> gluri.percent_decode
      |> result.try(fn(name) {
        case filepath.base_name(name) {
          "" | "." | ".." -> Error(Nil)
          name -> Ok(name)
        }
      })
  }
}

fn header_parameter(part: String, name: String) -> Result(String, Nil) {
  case string.split_once(part, "=") {
    Ok(#(found, value)) ->
      case string.lowercase(string.trim(found)) == name {
        True -> Ok(value)
        False -> Error(Nil)
      }
    Error(Nil) -> Error(Nil)
  }
}

fn trim_quotes(value: String) -> String {
  value
  |> strip_prefix("\"")
  |> strip_suffix("\"")
  |> strip_prefix("'")
  |> strip_suffix("'")
}

fn strip_prefix(value: String, prefix: String) -> String {
  use <- bool.guard(!string.starts_with(value, prefix), return: value)
  string.drop_start(value, string.length(prefix))
}

fn strip_suffix(value: String, suffix: String) -> String {
  use <- bool.guard(!string.ends_with(value, suffix), return: value)
  string.drop_end(value, string.length(suffix))
}

fn fallback_filename(url: String) -> String {
  gluri.parse(url)
  |> result.map(fn(uri) {
    case filepath.base_name(uri.path) {
      "" | "/" -> "artifact"
      name -> name
    }
  })
  |> result.unwrap("artifact")
}

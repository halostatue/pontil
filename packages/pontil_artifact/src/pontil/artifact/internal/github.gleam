//// GitHub REST client for cross-run artifact operations.

import gleam/dynamic/decode
import gleam/fetch
import gleam/http.{type Method, Delete, Get}
import gleam/http/request
import gleam/http/response.{type Response}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gluri
import pontil
import pontil/artifact/client.{type Client, type FindBy}
import pontil/artifact/error.{type PontilArtifactError}
import pontil/artifact/internal/settings
import pontil/artifact/types
import pontil/context

/// Lists artifacts for the selected workflow run.
pub fn list_artifacts(
  client: Client,
  selection: FindBy,
) -> Promise(Result(List(types.Artifact), PontilArtifactError)) {
  use maximum <- pontil.try_sync(settings.max_artifact_count())
  use first <- promise.try_await(list_page(client, selection, 1, None))
  let pages = int.min(page_count(first.total_count), page_count(maximum))
  use artifacts <- promise.try_await(collect_pages(
    client,
    selection,
    2,
    pages,
    first.artifacts,
  ))
  case first.total_count > maximum {
    True ->
      pontil.warning(
        "Workflow run "
        <> int.to_string(selection.workflow_run_id)
        <> " has "
        <> int.to_string(first.total_count)
        <> " artifacts, exceeding the limit of "
        <> int.to_string(maximum)
        <> ". Results will be incomplete.",
      )
    False -> Nil
  }
  promise.resolve(Ok(list.take(artifacts, maximum)))
}

/// Finds the newest artifact with a name in the selected workflow run.
pub fn find_artifact(
  client: Client,
  selection: FindBy,
  name: String,
  operation: error.ArtifactOperation,
) -> Promise(Result(types.Artifact, PontilArtifactError)) {
  use page <- promise.try_await(list_page(client, selection, 1, Some(name)))
  case
    list.max(page.artifacts, with: fn(left, right) {
      int.compare(left.id, right.id)
    })
  {
    Ok(artifact) -> promise.resolve(Ok(artifact))
    Error(Nil) ->
      promise.resolve(
        Error(error.ArtifactNotFound(error.ByName(name), operation)),
      )
  }
}

/// Finds an artifact by ID in the selected workflow run's listing.
pub fn find_artifact_by_id(
  client: Client,
  selection: FindBy,
  id: Int,
) -> Promise(Result(Option(types.Artifact), PontilArtifactError)) {
  use artifacts <- promise.try_await(list_artifacts(client, selection))
  case list.find(artifacts, fn(artifact) { artifact.id == id }) {
    Ok(artifact) -> promise.resolve(Ok(Some(artifact)))
    Error(Nil) -> promise.resolve(Ok(None))
  }
}

/// Deletes an artifact by numeric REST ID.
pub fn delete_artifact(
  client: Client,
  selection: FindBy,
  id: Int,
) -> Promise(Result(Int, PontilArtifactError)) {
  let method = types.GitHubDeleteArtifact
  use req <- pontil.try_sync(build_request(
    client.user_agent,
    selection,
    method,
    "/repos/"
      <> path_part(selection.repository_owner)
      <> "/"
      <> path_part(selection.repository_name)
      <> "/actions/artifacts/"
      <> int.to_string(id),
  ))
  let req = request.set_method(req, Delete)
  client.dispatch(
    client:,
    target: types.GitHubService(method),
    request: req,
    to_fetch_request: fetch.to_fetch_request,
    options: client.fetch_options(),
    read: fetch.read_text_body,
    classify: classify_empty(types.GitHubService(method), req.method, id, _),
  )
}

/// Captures an artifact download redirect without following it.
pub fn download_url(
  client: Client,
  selection: FindBy,
  id: Int,
) -> Promise(Result(String, PontilArtifactError)) {
  let method = types.GitHubDownloadArtifact
  use req <- pontil.try_sync(build_request(
    client.user_agent,
    selection,
    method,
    "/repos/"
      <> path_part(selection.repository_owner)
      <> "/"
      <> path_part(selection.repository_name)
      <> "/actions/artifacts/"
      <> int.to_string(id)
      <> "/zip",
  ))
  let options =
    client.fetch_options()
    |> client.redirect(client.ManualRedirects)
  client.dispatch(
    client:,
    target: types.GitHubService(method),
    request: req,
    to_fetch_request: fetch.to_fetch_request,
    options:,
    read: fetch.read_text_body,
    classify: classify_redirect(types.GitHubService(method), req.method, _),
  )
}

type ArtifactPage {
  ArtifactPage(total_count: Int, artifacts: List(types.Artifact))
}

fn list_page(
  client: Client,
  selection: FindBy,
  page: Int,
  name: Option(String),
) -> Promise(Result(ArtifactPage, PontilArtifactError)) {
  let method = types.GitHubListArtifacts
  use req <- pontil.try_sync(build_request(
    client.user_agent,
    selection,
    method,
    "/repos/"
      <> path_part(selection.repository_owner)
      <> "/"
      <> path_part(selection.repository_name)
      <> "/actions/runs/"
      <> int.to_string(selection.workflow_run_id)
      <> "/artifacts",
  ))
  let query = [
    #("per_page", int.to_string(settings.artifact_page_size)),
    #("page", int.to_string(page)),
    ..case name {
      Some(name) -> [#("name", name)]
      None -> []
    }
  ]
  let req = request.set_query(req, query)
  client.dispatch(
    client:,
    target: types.GitHubService(method),
    request: req,
    to_fetch_request: fetch.to_fetch_request,
    options: client.fetch_options(),
    read: fetch.read_text_body,
    classify: classify_json(
      types.GitHubService(method),
      req.method,
      artifact_page_decoder(),
      _,
    ),
  )
}

fn collect_pages(
  client: Client,
  selection: FindBy,
  page: Int,
  last_page: Int,
  artifacts: List(types.Artifact),
) -> Promise(Result(List(types.Artifact), PontilArtifactError)) {
  case page > last_page {
    True -> promise.resolve(Ok(artifacts))
    False -> {
      pontil.debug(
        "Fetching page " <> int.to_string(page) <> " of artifact list",
      )
      use response <- promise.try_await(list_page(client, selection, page, None))
      collect_pages(
        client,
        selection,
        page + 1,
        last_page,
        list.append(artifacts, response.artifacts),
      )
    }
  }
}

fn build_request(
  user_agent: String,
  selection: FindBy,
  method: types.GitHubServiceMethod,
  path: String,
) -> Result(request.Request(String), PontilArtifactError) {
  let url = context.api_url() <> path
  use req <- result.try(
    request.to(url)
    |> result.replace_error(error.request(error.InvalidGitHubUrl(method))),
  )
  req
  |> request.set_method(Get)
  |> request.set_header("accept", "application/vnd.github+json")
  |> request.set_header("x-github-api-version", "2022-11-28")
  |> request.set_header("authorization", "Bearer " <> selection.token)
  |> request.set_header("user-agent", user_agent)
  |> Ok
}

fn classify_json(
  target: types.RequestTarget,
  method: Method,
  decoder: decode.Decoder(value),
  response: Response(String),
) -> client.Decision(value) {
  case response.status >= 200 && response.status < 300 {
    True ->
      case json.parse(response.body, decoder) {
        Ok(value) -> client.Success(value)
        Error(decode_error) ->
          client.Failure(error.JsonError(target, method, decode_error))
      }
    False -> classify_error(target, method, response)
  }
}

fn classify_empty(
  target: types.RequestTarget,
  method: Method,
  value: value,
  response: Response(String),
) -> client.Decision(value) {
  case response.status >= 200 && response.status < 300 {
    True -> client.Success(value)
    False -> classify_error(target, method, response)
  }
}

fn classify_redirect(
  target: types.RequestTarget,
  method: Method,
  response: Response(String),
) -> client.Decision(String) {
  case response.status {
    302 ->
      case response.get_header(response, "location") {
        Ok(location) -> client.Success(location)
        Error(Nil) -> client.Failure(error.MissingRedirectLocation)
      }
    _ -> classify_error(target, method, response)
  }
}

fn classify_error(
  target: types.RequestTarget,
  method: Method,
  response: Response(String),
) -> client.Decision(value) {
  let status_error =
    error.UnexpectedStatus(target, method, response.status, None)
  case client.is_retryable_status(response.status) {
    True -> client.Retryable(status_error, client.retry_after(response))
    False -> client.Failure(status_error)
  }
}

fn artifact_page_decoder() -> decode.Decoder(ArtifactPage) {
  use total_count <- decode.optional_field("total_count", 0, decode.int)
  use artifacts <- decode.optional_field(
    "artifacts",
    [],
    decode.list(of: artifact_decoder()),
  )
  decode.success(ArtifactPage(total_count:, artifacts:))
}

fn artifact_decoder() -> decode.Decoder(types.Artifact) {
  use id <- decode.field("id", decode.int)
  use name <- decode.field("name", decode.string)
  use size <- decode.optional_field("size_in_bytes", 0, decode.int)
  use created_at <- decode.optional_field(
    "created_at",
    None,
    decode.optional(decode.string),
  )
  use digest <- decode.optional_field(
    "digest",
    None,
    decode.optional(decode.string),
  )
  decode.success(types.Artifact(id:, name:, size:, created_at:, digest:))
}

fn page_count(count: Int) -> Int {
  case count {
    0 -> 1
    _ ->
      { count + settings.artifact_page_size - 1 } / settings.artifact_page_size
  }
}

fn path_part(value: String) -> String {
  value |> gluri.percent_encode |> string.replace(each: "/", with: "%2F")
}

import gleam/int
import gleam/io
import gleam/javascript/promise
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gluri
import pontil/artifact/client
import pontil/artifact/internal/blob
import pontil/artifact/test_support
import take_promise

pub fn block_ids_have_fixed_width_test() {
  assert "MDAwMDAwMDA=" == blob.block_id(0)
  assert "MDAwMDAwMDE=" == blob.block_id(1)
  assert string.length(blob.block_id(1)) == string.length(blob.block_id(9999))
}

fn assert_operation_query(
  query: String,
  comp: String,
  block_id: Option(String),
) {
  let assert Ok(parameters) = gluri.parse_query(query)
  assert [#("sig", "abc/123=")]
    == list.filter(parameters, fn(parameter) { parameter.0 == "sig" })
  assert [#("comp", comp)]
    == list.filter(parameters, fn(parameter) {
      string.lowercase(parameter.0) == "comp"
    })
  let block_ids =
    list.filter(parameters, fn(parameter) {
      string.lowercase(parameter.0) == "blockid"
    })
  case block_id {
    Some(block_id) -> {
      assert [#("blockid", block_id)] == block_ids
    }
    None -> {
      assert [] == block_ids
    }
  }
}

pub fn block_query_replaces_reserved_parameters_and_preserves_sas_test() {
  let config =
    client.new()
    |> client.raw_send(with: fn(request) {
      assert client.new().user_agent
        == test_support.request_header(request, "user-agent")
      assert_operation_query(
        test_support.request_query(request),
        "block",
        Some(blob.block_id(3)),
      )
      promise.resolve(
        Ok(test_support.response(status: 201, headers: [], body: "")),
      )
    })
  let url =
    "https://blob.example/file?sig=abc%2F123%3D&comp=old&blockid=old&COMP=duplicate#fragment"

  blob.put_block(config, url, 3, <<1>>)
  |> promise.map(fn(result) {
    assert Ok(blob.Block(index: 3, id: blob.block_id(3), size: 1)) == result
  })
}

pub fn block_list_query_removes_stale_block_parameters_test() {
  let config =
    client.new()
    |> client.raw_send(with: fn(request) {
      assert client.new().user_agent
        == test_support.request_header(request, "user-agent")
      assert_operation_query(
        test_support.request_query(request),
        "blocklist",
        None,
      )
      promise.resolve(
        Ok(test_support.response(status: 201, headers: [], body: "")),
      )
    })
  let url =
    "https://blob.example/file?sig=abc%2F123%3D&comp=old&blockid=old#fragment"

  blob.commit_blocks(config, url, [], "application/octet-stream")
}

pub fn block_put_retries_in_the_task_function_test() {
  let base = client.new()
  let retry =
    client.Retry(
      ..base.retry,
      max_attempts: 3,
      sleep: fn(milliseconds) {
        io.println("sleep " <> int.to_string(milliseconds))
        promise.resolve(Nil)
      },
      jitter: fn() { 0.0 },
    )
  let config =
    base
    |> client.retry(with: retry)
    |> client.raw_send(with: fn(_) {
      io.println("send")
      promise.resolve(
        Ok(test_support.response(status: 500, headers: [], body: "server error")),
      )
    })

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      blob.put_block(config, "https://blob.example/file?sig=secret", 0, <<1, 2>>)
    }),
  )
  let assert Error(_) = result
  assert 3 == test_support.count_line(output, "send")
  assert 1 == test_support.count_line(output, "sleep 8000")
  assert 1 == test_support.count_line(output, "sleep 12000")
  promise.resolve(Nil)
}

pub fn block_put_does_not_retry_nonretryable_status_test() {
  let config =
    client.new()
    |> client.raw_send(with: fn(_) {
      io.println("send")
      promise.resolve(
        Ok(test_support.response(status: 400, headers: [], body: "bad request")),
      )
    })

  use #(result, output) <- promise.await(
    take_promise.with_stdout(fn() {
      blob.put_block(config, "https://blob.example/file?sig=secret", 0, <<1>>)
    }),
  )
  let assert Error(_) = result
  assert 1 == test_support.count_line(output, "send")
  promise.resolve(Nil)
}

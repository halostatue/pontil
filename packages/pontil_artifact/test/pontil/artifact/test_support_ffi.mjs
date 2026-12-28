import { spawnSync } from "node:child_process";
import { symlinkSync } from "node:fs";
import process from "node:process";
import { crc32, deflateRawSync } from "node:zlib";

export function canCreateSymlinks() {
  return process.versions.deno === undefined;
}

export function createSymlink(target, path) {
  symlinkSync(target, path);
  return true;
}

export function fetchResponse(status, headers, body) {
  const responseBody = [204, 205, 304].includes(status) ? null : body;
  return new globalThis.Response(responseBody, { status, headers: [...headers] });
}

export function requestUrl(request) {
  return request.url;
}

export function requestPath(request) {
  return new URL(request.url).pathname;
}

export function requestQuery(request) {
  return new URL(request.url).search.slice(1);
}

export function requestMethod(request) {
  return request.method;
}

export function requestRedirect(request) {
  return request.redirect;
}

export function requestHeader(request, name) {
  return request.headers.get(name) ?? "";
}

export function requestBody(request) {
  return request.clone().text();
}

export function rangeResponse(bits, range, contentType) {
  const bytes = Buffer.from(bits.rawBuffer);
  let start;
  let end;
  if (range.startsWith("bytes=-")) {
    const count = Number(range.slice(7));
    start = Math.max(bytes.length - count, 0);
    end = bytes.length - 1;
  } else {
    const match = /^bytes=(\d+)-(\d*)$/.exec(range);
    start = Number(match[1]);
    end = match[2] === "" ? bytes.length - 1 : Number(match[2]);
  }
  const body = bytes.subarray(start, end + 1);
  return new Response(body, {
    status: 206,
    headers: {
      "content-range": `bytes ${start}-${end}/${bytes.length}`,
      "content-type": contentType,
      etag: '"fixture-etag"',
    },
  });
}

export function rangeResponseWithoutEtag(bits, range, contentType) {
  const response = rangeResponse(bits, range, contentType);
  const headers = new Headers(response.headers);
  headers.delete("etag");
  return new Response(response.body, { status: response.status, headers });
}

export function failingRangeResponse(bits, range, contentType, count) {
  const bytes = Buffer.from(bits.rawBuffer);
  const match = /^bytes=(\d+)-(\d*)$/.exec(range);
  const start = Number(match[1]);
  const end = Math.min(start + count, bytes.length);
  const chunk = bytes.subarray(start, end);
  let delivered = false;
  const stream = new ReadableStream({
    pull(controller) {
      if (!delivered) {
        delivered = true;
        controller.enqueue(chunk);
      } else {
        controller.error(new Error("fixture range failure"));
      }
    },
  });
  return new Response(stream, {
    status: 206,
    headers: {
      "content-range": `bytes ${start}-${end - 1}/${bytes.length}`,
      "content-type": contentType,
      etag: '"fixture-etag"',
    },
  });
}

export function stalledResponse() {
  return new Response(new ReadableStream({ pull() {} }), { status: 200 });
}

export function failingResponse(status, headers, body) {
  const bytes = new TextEncoder().encode(body);
  let delivered = false;
  const stream = new ReadableStream({
    pull(controller) {
      if (!delivered) {
        delivered = true;
        controller.enqueue(bytes);
      } else {
        controller.error(new Error("fixture stream failure"));
      }
    },
  });
  return new globalThis.Response(stream, { status, headers: [...headers] });
}

export function newCounter() {
  return { value: 0 };
}

export function next(counter) {
  const value = counter.value;
  counter.value += 1;
  return value;
}

export async function requestBodySize(request) {
  return (await request.clone().arrayBuffer()).byteLength;
}

// Official 7-Zip installs as `7zz` (Homebrew, upstream releases); Debian and Ubuntu
// package the same program as `7z`. Only a missing `7zz` falls through to `7z`.
function sevenZip(args) {
  for (const command of ["7zz", "7z"]) {
    const result = spawnSync(command, args, { stdio: "ignore" });
    if (result.error?.code !== "ENOENT") return result.status ?? 1;
  }
  return 1;
}

export function testZip(path) {
  return sevenZip(["t", "-y", "-bd", path]);
}

export function extractZip(path, directory) {
  return sevenZip(["x", "-y", "-bd", `-o${directory}`, path]);
}

export function mutateZip(bytes, mode) {
  const buffer = Buffer.from(bytes.rawBuffer);
  const central = buffer.indexOf(Buffer.from([0x50, 0x4b, 0x01, 0x02]));
  if (mode === "crc") {
    buffer.writeUInt32LE((buffer.readUInt32LE(central + 16) ^ 0xffffffff) >>> 0, central + 16);
  } else if (mode === "encrypted") {
    buffer.writeUInt16LE(buffer.readUInt16LE(central + 8) | 1, central + 8);
    buffer.writeUInt16LE(buffer.readUInt16LE(6) | 1, 6);
  }
  return buffer.toString("base64");
}

export function zipOne(name, contents, deflate, zip64) {
  const nameBytes = Buffer.from(name);
  const input = Buffer.from(contents);
  const data = deflate ? deflateRawSync(input) : input;
  const method = deflate ? 8 : 0;
  const checksum = crc32(input);
  const zip64Extra = zip64
    ? (() => {
        const extra = Buffer.alloc(4 + 24);
        extra.writeUInt16LE(1, 0);
        extra.writeUInt16LE(24, 2);
        extra.writeBigUInt64LE(BigInt(input.length), 4);
        extra.writeBigUInt64LE(BigInt(data.length), 12);
        extra.writeBigUInt64LE(0n, 20);
        return extra;
      })()
    : Buffer.alloc(0);

  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0);
  local.writeUInt16LE(zip64 ? 45 : 20, 4);
  local.writeUInt16LE(method, 8);
  local.writeUInt32LE(checksum, 14);
  local.writeUInt32LE(zip64 ? 0xffffffff : data.length, 18);
  local.writeUInt32LE(zip64 ? 0xffffffff : input.length, 22);
  local.writeUInt16LE(nameBytes.length, 26);
  local.writeUInt16LE(zip64Extra.length, 28);

  const centralOffset = local.length + nameBytes.length + zip64Extra.length + data.length;
  const central = Buffer.alloc(46);
  central.writeUInt32LE(0x02014b50, 0);
  central.writeUInt16LE(45, 4);
  central.writeUInt16LE(zip64 ? 45 : 20, 6);
  central.writeUInt16LE(method, 10);
  central.writeUInt32LE(checksum, 16);
  central.writeUInt32LE(zip64 ? 0xffffffff : data.length, 20);
  central.writeUInt32LE(zip64 ? 0xffffffff : input.length, 24);
  central.writeUInt16LE(nameBytes.length, 28);
  central.writeUInt16LE(zip64Extra.length, 30);
  central.writeUInt32LE(zip64 ? 0xffffffff : 0, 42);
  const centralSize = central.length + nameBytes.length + zip64Extra.length;

  const parts = [local, nameBytes, zip64Extra, data, central, nameBytes, zip64Extra];
  if (zip64) {
    const zip64End = Buffer.alloc(56);
    zip64End.writeUInt32LE(0x06064b50, 0);
    zip64End.writeBigUInt64LE(44n, 4);
    zip64End.writeUInt16LE(45, 12);
    zip64End.writeUInt16LE(45, 14);
    zip64End.writeBigUInt64LE(1n, 24);
    zip64End.writeBigUInt64LE(1n, 32);
    zip64End.writeBigUInt64LE(BigInt(centralSize), 40);
    zip64End.writeBigUInt64LE(BigInt(centralOffset), 48);
    const locator = Buffer.alloc(20);
    locator.writeUInt32LE(0x07064b50, 0);
    locator.writeBigUInt64LE(BigInt(centralOffset + centralSize), 8);
    locator.writeUInt32LE(1, 16);
    parts.push(zip64End, locator);
  }
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(zip64 ? 0xffff : 1, 8);
  end.writeUInt16LE(zip64 ? 0xffff : 1, 10);
  end.writeUInt32LE(zip64 ? 0xffffffff : centralSize, 12);
  end.writeUInt32LE(zip64 ? 0xffffffff : centralOffset, 16);
  parts.push(end);
  return Buffer.concat(parts).toString("base64");
}

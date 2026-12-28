import { createDeflateRaw, createInflateRaw, constants, crc32 } from "node:zlib";

export function createDeflater(level) {
  return createDeflateRaw({ level });
}

export function crc32Chunk(bytes, previous) {
  return crc32(bytes.rawBuffer, previous);
}

export function deflateChunk(deflater, input, final) {
  return transformChunk(deflater, input, final);
}

export function createInflater() {
  return createInflateRaw();
}

export function inflateChunk(inflater, input, final) {
  return transformChunk(inflater, input, final);
}

function transformChunk(inflater, input, final) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    const onData = (chunk) => chunks.push(chunk);
    const onError = (error) => {
      cleanup();
      reject(error);
    };
    const cleanup = () => {
      inflater.off("data", onData);
      inflater.off("error", onError);
    };
    const finish = () => {
      cleanup();
      resolve(Buffer.concat(chunks).toString("base64"));
    };

    inflater.on("data", onData);
    inflater.once("error", onError);

    if (final) {
      inflater.once("end", finish);
      inflater.end(input.rawBuffer);
    } else {
      inflater.write(input.rawBuffer, (error) => {
        if (error) {
          onError(error);
          return;
        }
        inflater.flush(constants.Z_SYNC_FLUSH, (flushError) => {
          if (flushError) {
            onError(flushError);
          } else {
            finish();
          }
        });
      });
    }
  });
}

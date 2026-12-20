#!/usr/bin/env node

// Line coverage for a Gleam package on the JavaScript target, using Node.
//
// Usage: coverage.mjs [--details] [DIR]
//
// DIR is the package directory (default: the current directory). Run it after
// `gleam build --target javascript`, with `javascript.source_maps = true` in gleam.toml:
//
// ```sh
// node .config/cover/coverage.mjs --details packages/pontil_core
// ```
//
// The test module's `main/0` runs under Node with `NODE_V8_COVERAGE` set. The raw V8
// block coverage is then mapped to `.gleam` lines through Gleam's source maps: each
// source map segment gets the count of the innermost V8 range that contains its generated
// position. A line is covered if any segment mapping to it ran, and partial (`~`) if some
// of its segments ran and others did not. Lines with no mapping (doc comments, imports)
// and lines that are only closing brackets are not counted.
//
// Only modules under `src/` are reported. A missing source map is reported as UNKNOWN,
// not 100%. Exits with the test run's status.

import { spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const BASE64 =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

const args = process.argv.slice(2);
const details = args.includes("--details");
const rest = args.filter((arg) => arg !== "--details");
const dir = rest[0] ?? ".";

process.chdir(dir);

const name = packageName();
const dist = join("build", "dev", "javascript", name);
const rawDir = resolve("build", "dev", "coverage-js");
const entry = join(dist, "gleam_cover_entry.mjs");

if (!existsSync(join(dist, `${name}_test.mjs.map`))) {
  console.error(
    `No source maps in ${dist}. Set [javascript] source_maps = true in ` +
      "gleam.toml and run `gleam build --target javascript`.",
  );
  process.exit(2);
}

rmSync(rawDir, { recursive: true, force: true });
mkdirSync(rawDir, { recursive: true });
writeFileSync(entry, `import { main } from "./${name}_test.mjs";\nmain();\n`);

const run = spawnSync(process.execPath, [entry], {
  stdio: ["ignore", "pipe", "pipe"],
  env: { ...process.env, NODE_V8_COVERAGE: rawDir },
});

// Keep successful output quiet; show test output only when the run fails.
if (run.status !== 0) {
  if (run.stdout) process.stdout.write(run.stdout);
  if (run.stderr) process.stderr.write(run.stderr);
}

const ranges = loadRanges(rawDir);
const report = gleamModules("src")
  .map((rel) => analyse(rel, ranges.get(resolve(dist, rel + ".mjs")) ?? []))
  .sort((a, b) => a.module.localeCompare(b.module));

for (const r of report) {
  if (r.unknown) {
    console.log(`${r.src}: coverage UNKNOWN (source map missing)`);
  } else if (details) {
    printUncovered(r);
  }
}
printSummary(report);

process.exit(run.status ?? 1);

function packageName() {
  const toml = readFileSync("gleam.toml", "utf8");
  const match = toml.match(/^\s*name\s*=\s*["'](\w+)["']/m);
  if (!match) throw new Error("No package name in gleam.toml");
  return match[1];
}

// Module paths relative to dir, without extension: ["pontil/context", ...].
function gleamModules(dir, prefix = "") {
  return readdirSync(join(dir, prefix), { withFileTypes: true }).flatMap(
    (entry) => {
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.isDirectory()) return gleamModules(dir, rel);
      return entry.name.endsWith(".gleam") ? [rel.slice(0, -6)] : [];
    },
  );
}

// Map(absolute .mjs path, [{ start, end, count }]) from all V8 coverage files.
function loadRanges(dir) {
  const byFile = new Map();
  for (const file of readdirSync(dir)) {
    if (!file.endsWith(".json")) continue;
    const { result } = JSON.parse(readFileSync(join(dir, file), "utf8"));
    for (const script of result) {
      if (!script.url.startsWith("file:")) continue;
      const path = fileURLToPath(script.url);
      const list = byFile.get(path) ?? [];
      for (const fn of script.functions) {
        for (const r of fn.ranges) {
          list.push({ start: r.startOffset, end: r.endOffset, count: r.count });
        }
      }
      byFile.set(path, list);
    }
  }
  return byFile;
}

// Count for a generated offset: the innermost range containing it wins.
function countAt(ranges, offset) {
  let best = null;
  for (const r of ranges) {
    if (r.start <= offset && offset < r.end) {
      if (best === null || r.end - r.start <= best.end - best.start) best = r;
    }
  }
  return best === null ? 0 : best.count;
}

function analyse(rel, ranges) {
  const src = join("src", rel + ".gleam");
  const source = readFileSync(src, "utf8").split("\n");
  const jsFile = join(dist, rel + ".mjs");
  const mapFile = jsFile + ".map";
  const lines = new Map(); // line -> { hit, miss }

  if (!existsSync(mapFile)) {
    return { module: rel, src, source, lines: 0, covered: 0, missed: [], partial: [], unknown: true };
  }

  const js = readFileSync(jsFile, "utf8");
  const lineStarts = [0];
  for (let i = 0; i < js.length; i++) {
    if (js[i] === "\n") lineStarts.push(i + 1);
  }
  for (const seg of segments(JSON.parse(readFileSync(mapFile, "utf8")))) {
    const line = seg.srcLine + 1;
    if (!isCode(source[line - 1])) continue;
    const offset = lineStarts[seg.genLine] + seg.genCol;
    const entry = lines.get(line) ?? { hit: 0, miss: 0 };
    if (countAt(ranges, offset) > 0) entry.hit++;
    else entry.miss++;
    lines.set(line, entry);
  }

  const sorted = [...lines].sort((a, b) => a[0] - b[0]);
  return {
    module: rel,
    src,
    source,
    lines: sorted.length,
    covered: sorted.filter(([, e]) => e.hit > 0).length,
    missed: sorted.filter(([, e]) => e.hit === 0).map(([n]) => n),
    partial: sorted
      .filter(([, e]) => e.hit > 0 && e.miss > 0)
      .map(([n]) => n),
    unknown: false,
  };
}

function isCode(text = "") {
  const t = text.trim();
  return t !== "" && !t.startsWith("//") && !/^[)\]}]+[,;]?$/.test(t);
}

// Decodes source map `mappings` into { genLine, genCol, srcLine } segments (0-based).
// Gleam maps have a single source, so the source index is ignored.
function* segments(map) {
  let srcLine = 0;
  const lines = map.mappings.split(";");
  for (let genLine = 0; genLine < lines.length; genLine++) {
    let genCol = 0;
    for (const segment of lines[genLine].split(",")) {
      if (segment === "") continue;
      const f = decodeVlq(segment);
      genCol += f[0];
      if (f.length < 4) continue;
      srcLine += f[2];
      yield { genLine, genCol, srcLine };
    }
  }
}

function decodeVlq(segment) {
  const values = [];
  let value = 0;
  let shift = 0;
  for (const ch of segment) {
    const digit = BASE64.indexOf(ch);
    value += (digit & 31) << shift;
    if (digit & 32) {
      shift += 5;
    } else {
      values.push(value & 1 ? -(value >>> 1) : value >>> 1);
      value = 0;
      shift = 0;
    }
  }
  return values;
}

function pct(n, d) {
  return d === 0 ? "100.0%" : `${((100 * n) / d).toFixed(1)}%`;
}

function printSummary(report) {
  const row = (m, c, t) =>
    `${m.padEnd(45)} ${String(c).padStart(8)} ${String(t).padStart(8)} ` +
    pct(c, t).padStart(7);
  console.log(
    `\n${"module".padEnd(45)} ${"covered".padStart(8)} ` +
      `${"lines".padStart(8)} ${"pct".padStart(7)}`,
  );
  let c = 0;
  let t = 0;
  let unknown = 0;
  for (const r of report) {
    if (r.unknown) {
      console.log(`${r.module.padEnd(45)} ${"UNKNOWN".padStart(8)}`);
      unknown++;
      continue;
    }
    console.log(row(r.module, r.covered, r.lines));
    c += r.covered;
    t += r.lines;
  }
  if (unknown > 0) {
    console.log(row("TOTAL (known)", c, t));
    console.log(`${unknown} module(s) had unknown coverage\n`);
  } else {
    console.log(row("TOTAL", c, t) + "\n");
  }
}

function printUncovered(r) {
  if (r.missed.length === 0 && r.partial.length === 0) return;
  console.log(r.src);
  const all = [
    ...r.missed.map((n) => [n, " "]),
    ...r.partial.map((n) => [n, "~"]),
  ].sort((a, b) => a[0] - b[0]);
  for (const [n, mark] of all) {
    console.log(`  ${mark}${String(n).padStart(5)}  ${r.source[n - 1].trimEnd()}`);
  }
  console.log();
}

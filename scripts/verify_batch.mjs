import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createWriteStream, mkdtempSync, readFileSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const program = join(root, '_build/js/release/build/cmd/main/main.js');

function start(args) {
  const child = spawn(process.execPath, ['--max-old-space-size=64', program, ...args], {
    cwd: root, stdio: ['ignore', 'pipe', 'pipe'], timeout: 30_000,
  });
  let stderr = '';
  child.stderr.setEncoding('utf8').on('data', chunk => { stderr += chunk; });
  const done = once(child, 'close').then(([code, signal]) => ({ code, signal, stderr }));
  return { child, done };
}

const folder = mkdtempSync(join(tmpdir(), 'moonlocale-batch-'));
const source = join(folder, 'base.json');
const output = join(folder, 'report.json');
const missing = join(folder, 'missing.json');
const targets = Array.from({ length: 24 }, (_, index) => join(folder, `locale-${index}.json`));
try {
  const keys = Array.from({ length: 4000 }, (_, index) => `help.${String(index).padStart(4, '0')}`);
  writeFileSync(source, JSON.stringify(Object.fromEntries(keys.map(key => [key, 'Hello {name}']))));
  const translation = JSON.stringify(Object.fromEntries(keys.map(key => [key, 'Hello'])));
  for (const target of targets) writeFileSync(target, translation);
  const paths = [...targets.slice(0, 12), missing, ...targets.slice(12)];
  for (const [format, version] of [['json', 1], ['json-v2', 2]]) {
    const { child, done } = start(['check-many', '--format', format, source, ...paths]);
    // Delaying each pipe read forces the CLI to respect backpressure.
    const slowReader = new Transform({
      transform(chunk, _encoding, callback) { setTimeout(() => callback(null, chunk), 1); },
    });
    const [result] = await Promise.all([done, pipeline(child.stdout, slowReader, createWriteStream(output))]);
    assert.deepEqual(result, { code: 2, signal: null, stderr: '' });
    const report = JSON.parse(readFileSync(output, 'utf8'));
    assert.equal(report.version, version);
    assert.equal(report.status, 2);
    assert.deepEqual(report.results.map(row => row.target_path), paths);
    for (const row of report.results) {
      if (row.target_path === missing) {
        assert.equal(row.status, 2);
        assert.match(row.io_error, /ENOENT/);
        assert.equal(row.diagnostics.length, 0);
      } else {
        assert.equal(row.status, 1);
        assert.equal(row.diagnostics.length, keys.length);
        const first = version === 1 ? row.diagnostics[0] : row.diagnostics[0].diagnostic;
        assert.equal(first.key, keys[0]);
        assert.equal(first.code, 'missing_argument');
      }
    }
  }
  // A single maximum-size catalog must not create a full JSON tree per report.
  const ids = Array.from({ length: 20_000 }, (_, i) => 'id' + String(i).padStart(5, '0'));
  writeFileSync(source, JSON.stringify(Object.fromEntries(ids.map(id => [id, 'Hello {user}']))));
  writeFileSync(targets[0], JSON.stringify(Object.fromEntries(ids.map(id => [id, 'Hello']))));
  for (const format of ['json', 'json-v2']) {
    for (const command of ['check', 'check-many']) {
      const { child, done } = start([command, source, targets[0], '--format', format]);
      const [result] = await Promise.all([done, pipeline(child.stdout, createWriteStream(output))]);
      assert.deepEqual(result, { code: 1, signal: null, stderr: '' });
      const report = JSON.parse(readFileSync(output, 'utf8'));
      const rows = command === 'check' ? report.diagnostics : report.results[0].diagnostics;
      assert.equal(rows.length, ids.length);
      for (const [index, row] of rows.entries()) {
        const diagnostic = format === 'json' ? row : row.diagnostic;
        assert.equal(diagnostic.key, ids[index]);
        assert.equal(diagnostic.code, 'missing_argument');
      }
    }
  }
  // Exercise the catalog limit with distinct non-trivial messages. A single
  // change at the end must not affect a subsequent clean comparison.
  for (const [pattern, token, code] of [
    ['{n, plural, one {#} other {#}}', '#', 'missing_plural_number'],
    ['{role, select, admin {{user}} other {Hi}}', '{user}', 'missing_argument'],
    ['{name} {date, date} {count, number}', '{name}', 'missing_argument'],
    ['{r,select,a {{n,plural,one {#} other {#}}} other {{user}}}', '#', 'missing_plural_number'],
    ['{r,select,a {{u}} b {{v}} c {{w}} other {{z}}}', '{w}', 'missing_argument'],
  ]) {
    const entries = Object.fromEntries(ids.map(id => [id, id + pattern]));
    const contents = JSON.stringify(entries);
    writeFileSync(source, contents);
    const last = ids.at(-1);
    entries[last] = entries[last].replace(token, '');
    writeFileSync(targets[0], JSON.stringify(entries));
    const { child, done } = start(['check-many', '--format', 'json-v2', source, targets[0], source]);
    const [result] = await Promise.all([done, pipeline(child.stdout, createWriteStream(output))]);
    assert.deepEqual(result, { code: 1, signal: null, stderr: '' });
    const { results } = JSON.parse(readFileSync(output, 'utf8'));
    assert.deepEqual(results.map(row => [row.status, row.diagnostics.length]), [[1, 1], [0, 0]]);
    const [{ diagnostic, reference_at }] = results[0].diagnostics;
    assert.deepEqual([diagnostic.key, diagnostic.code], [last, code]);
    assert.equal(reference_at.column, contents.indexOf(token, contents.lastIndexOf(last)) + 1);
  }
  // Lint should stream one error per ID without comparing a catalog with itself.
  writeFileSync(source, JSON.stringify(Object.fromEntries(ids.map(id => [id, '{v, bad}']))));
  {
    const { child, done } = start(['lint', source, '--format', 'json-v2']);
    const [result] = await Promise.all([done, pipeline(child.stdout, createWriteStream(output))]);
    assert.deepEqual(result, { code: 2, signal: null, stderr: '' });
    const report = JSON.parse(readFileSync(output, 'utf8'));
    assert.equal(report.status, 2);
    assert.equal(report.diagnostics.length, ids.length);
    for (const [i, { diagnostic }] of report.diagnostics.entries()) {
      assert.equal(diagnostic.key, ids[i]);
      assert.equal(diagnostic.code, 'invalid_pattern');
      assert.equal(diagnostic.side, 'source');
    }
  }
  // The full batch cannot fit in the child's heap as a single report.
  {
    const paths = [source, missing, source, 'examples/cart/en.json', source];
    const { child, done } = start(['lint-many', '--format', 'json-v2', ...paths]);
    const [result] = await Promise.all([done, pipeline(child.stdout, createWriteStream(output))]);
    assert.deepEqual(result, { code: 2, signal: null, stderr: '' });
    const report = JSON.parse(readFileSync(output, 'utf8'));
    assert.equal(report.status, 2);
    assert.deepEqual(report.results.map(row => row.source_path), paths);
    assert.deepEqual(report.results.map(row => row.status), [2, 2, 2, 0, 2]);
    assert.deepEqual(report.results.map(row => row.diagnostics.length), [20_000, 0, 20_000, 0, 20_000]);
    assert.match(report.results[1].source_io_error, /ENOENT/);
    assert.equal(report.results.at(-1).diagnostics.at(-1).diagnostic.key, ids.at(-1));
  }
  // Fill a file with one message, keeping the final placeholder at a known
  // raw position even when each decoded character spans multiple bytes.
  const limit = 2 * 1024 * 1024;
  for (const token of ['x', '\\n', '\\u0041', '\\uD83D\\uDE42']) {
    const head = '{"id":"';
    const tail = '{user}"}';
    const width = limit - head.length - tail.length;
    const prefix = token.repeat(Math.floor(width / token.length)).padEnd(width, 'x');
    writeFileSync(source, head + prefix + tail);
    writeFileSync(targets[0], head + prefix + '"}');
    const { child, done } = start(['check-many', '--format', 'json-v2', source, targets[0], source]);
    const [result] = await Promise.all([done, pipeline(child.stdout, createWriteStream(output))]);
    assert.deepEqual(result, { code: 1, signal: null, stderr: '' });
    const report = JSON.parse(readFileSync(output, 'utf8'));
    assert.deepEqual(report.results.map(row => row.status), [1, 0]);
    const [finding] = report.results[0].diagnostics;
    assert.equal(finding.diagnostic.code, 'missing_argument');
    assert.deepEqual(finding.reference_at, { line: 1, column: head.length + prefix.length + 1 });
  }
  for (const command of [
    ['lint', 'examples/cart/en.json', '--format', 'json-v2'],
    ['lint-many', 'examples/cart/en.json', 'examples/cart/ru-fixed.json', '--format', 'json-v2'],
    ['check', 'examples/cart/en.json', 'examples/cart/ru-fixed.json', '--format', 'json-v2'],
    ['check-many', '--format', 'json-v2', 'examples/cart/en.json', 'examples/cart/ru-fixed.json'],
  ]) {
    const { child, done } = start(command);
    child.stdout.destroy();
    const result = await done;
    assert.equal(result.code, 2);
    assert.equal(result.signal, null);
    assert.match(result.stderr, /Cannot write report/);
  }
  console.log('Verified 96,000 batch findings, 20,000 findings per catalog, five dense catalogs, four 2 MiB single messages under a 64 MiB old-space limit, and closed pipes.');
} finally {
  for (const file of [source, output, ...targets]) rmSync(file, { force: true });
  rmdirSync(folder);
}

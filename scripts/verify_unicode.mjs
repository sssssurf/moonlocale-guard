import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const program = join(root, '_build/js/release/build/cmd/main/main.js');
const excluded = /[\p{Pattern_Syntax}\p{Pattern_White_Space}\p{Cc}\p{Bidi_Control}]/u;
const directory = mkdtempSync(join(tmpdir(), 'moonlocale-unicode-'));
const source = join(directory, 'source.json');
const target = join(directory, 'target.json');

function check(codepoints) {
  const baseline = {};
  const candidate = {};
  const expected = new Map();
  for (const codepoint of codepoints) {
    const char = String.fromCodePoint(codepoint);
    const key = `u${codepoint.toString(16).padStart(6, '0')}`;
    baseline[key] = 'text';
    candidate[key] = `{a${char}b}`;
    expected.set(key, excluded.test(char) ? 'invalid_pattern' : 'extra_argument');
  }
  writeFileSync(source, JSON.stringify(baseline));
  writeFileSync(target, JSON.stringify(candidate));
  const result = spawnSync(process.execPath, [program, 'check', source, target, '--format', 'json'], {
    cwd: root, encoding: 'utf8', timeout: 20_000, maxBuffer: 8 * 1024 * 1024,
  });
  if (result.error) throw result.error;
  const expectedStatus = [...expected.values()].includes('invalid_pattern') ? 2 : 1;
  assert.equal(result.status, expectedStatus, result.stderr);
  const { version, diagnostics } = JSON.parse(result.stdout);
  assert.equal(version, 1);
  assert.equal(diagnostics.length, expected.size);
  for (const diagnostic of diagnostics) {
    assert.equal(diagnostic.side, 'target');
    assert.equal(diagnostic.code, expected.get(diagnostic.key), `Unicode case ${diagnostic.key}`);
    expected.delete(diagnostic.key);
  }
  assert.equal(expected.size, 0);
  return codepoints.length;
}

try {
  // Compare all BMP Unicode scalars and representative supplementary scalars
  // using Node's Unicode property tests, independently of the MoonBit tables.
  let audited = 0;
  for (let base = 0; base < 0x10000; base += 8192) {
    const codepoints = Array.from({ length: 8192 }, (_, index) => base + index)
      .filter(codepoint => codepoint < 0xD800 || codepoint > 0xDFFF);
    audited += check(codepoints);
  }
  audited += check([0x10000, 0x10400, 0x1D11E, 0x1F680, 0x20000, 0x10FFFF]);
  console.log(`Checked ${audited} identifier scalars against Node Unicode ${process.versions.unicode} properties.`);
} finally {
  rmSync(source, { force: true });
  rmSync(target, { force: true });
  rmdirSync(directory);
}

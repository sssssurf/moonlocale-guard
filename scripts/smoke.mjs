import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const program = process.argv[2] ?? join(root, '_build/js/release/build/cmd/main/main.js');

function invoke(args, status) {
  const run = spawnSync(process.execPath, [program, ...args], {
    cwd: root,
    encoding: 'utf8',
    timeout: 10_000,
  });
  if (run.error) throw run.error;
  assert.equal(run.status, status, `${args.join(' ')}\n${run.stdout}\n${run.stderr}`);
  return run;
}

function report(source, target, status) {
  const run = invoke(['check', source, target, '--format', 'json'], status);
  assert.equal(run.stderr, '');
  const result = JSON.parse(run.stdout);
  assert.equal(result.version, 1);
  return result.diagnostics;
}

function batchReport(source, targets, status) {
  const run = invoke(['check-many', '--format', 'json', source, ...targets], status);
  assert.equal(run.stderr, '');
  const result = JSON.parse(run.stdout);
  assert.equal(result.version, 1);
  assert.equal(result.source_path, source);
  assert.equal(result.status, status);
  return result;
}

const scenarios = [
  ['notifications', 'zh', [['missing_argument', ['role:admin', 'n:other'], ['role:admin', 'n:other']]]],
  ['cart', 'ru', [['missing_argument', ['n:few'], ['n:other']]]],
  ['pickup', 'zh', [
    ['argument_type_changed', ['status:other'], ['status:other']],
    ['extra_branch', ['status:prepared'], []],
    ['missing_branch', ['status:ready'], ['status:ready']],
  ]],
];

for (const [scenario, locale, expected] of scenarios) {
  const directory = `examples/${scenario}`;
  const source = `${directory}/en.json`;
  const broken = `${directory}/${locale}-broken.json`;
  const fixed = `${directory}/${locale}-fixed.json`;
  const diagnostics = report(source, broken, 1);
  assert.deepEqual(diagnostics.map(d => [d.code, d.path, d.reference_path]), expected);
  assert.deepEqual(report(source, broken, 1), diagnostics);
  assert.deepEqual(report(source, fixed, 0), []);
  assert.match(invoke(['check', source, broken], 1).stdout, /target .* @\d+: /);
  assert.match(invoke(['check', source, fixed], 0).stdout, /^OK:/);
}

const base = 'examples/cart/en.json';
const chinese = 'examples/cart/zh-fixed.json';
const russian = 'examples/cart/ru-fixed.json';
const brokenRussian = 'examples/cart/ru-broken.json';
const passingBatch = batchReport(base, [chinese, russian], 0);
assert.deepEqual(passingBatch.results, [
  { target_path: chinese, status: 0, diagnostics: [] },
  { target_path: russian, status: 0, diagnostics: [] },
]);
const mixedBatch = batchReport(base, [brokenRussian, chinese], 1);
assert.deepEqual(mixedBatch.results.map(result => [result.target_path, result.status]), [
  [brokenRussian, 1], [chinese, 0],
]);
assert.deepEqual(mixedBatch.results[0].diagnostics, report(base, brokenRussian, 1));
assert.match(invoke(['check-many', base, chinese, brokenRussian], 1).stdout, /Batch status 1 across 2 target catalogs/);

const workspace = mkdtempSync(join(tmpdir(), 'moonlocale-guard-'));
const sourcePath = join(workspace, 'source.json');
const targetPath = join(workspace, 'target with spaces.json');
try {
  const source = {};
  const clean = {};
  const damaged = {};
  const expected = [];
  for (let index = 0; index < 32; index++) {
    const key = `notice.${String(index).padStart(2, '0')}`;
    const arg = `{team_${index}}`;
    const tail = ` other {Public: ${arg}}}`;
    const messages = branch => `{role, select, staff {{n, plural, ${branch}}}${tail}`;
    source[key] = messages(`one {One: ${arg}} other {# for ${arg}}`);
    clean[key] = messages(`one {One: ${arg}} few {# for ${arg}} other {# for ${arg}}`);
    const branch = index % 2 === 0 ? 'few' : 'other';
    const few = branch === 'few' ? '' : arg;
    const other = branch === 'other' ? '' : arg;
    damaged[key] = messages(`one {One: ${arg}} few {# for ${few}} other {# for ${other}}`);
    expected.push([key, 'missing_argument', ['role:staff', `n:${branch}`], ['role:staff', 'n:other']]);
  }
  writeFileSync(sourcePath, JSON.stringify(source));
  writeFileSync(targetPath, JSON.stringify(clean));
  assert.deepEqual(report(sourcePath, targetPath, 0), []);
  writeFileSync(targetPath, JSON.stringify(damaged));
  const actual = report(sourcePath, targetPath, 1);
  assert.deepEqual(actual.map(d => [d.key, d.code, d.path, d.reference_path]), expected);

  writeFileSync(targetPath, '{"id":"ok","\\u0069d":"duplicate"}');
  assert.deepEqual(report(sourcePath, targetPath, 2).map(d => d.code), ['invalid_catalog']);
  writeFileSync(sourcePath, '{"id":"ok"}');
  writeFileSync(targetPath, '{"id":"{unclosed"}');
  assert.deepEqual(report(sourcePath, targetPath, 2).map(d => d.code), ['invalid_pattern']);
  const syntax = batchReport(sourcePath, [targetPath, sourcePath], 2);
  assert.deepEqual(syntax.results.map(result => result.status), [2, 0]);
  assert.deepEqual(syntax.results[0].diagnostics.map(d => d.code), ['invalid_pattern']);
  writeFileSync(targetPath, Buffer.from([0xc3, 0x28]));
  assert.match(invoke(['check', sourcePath, targetPath], 2).stderr, /Invalid UTF-8/);
  const missing = join(workspace, 'missing');
  assert.match(invoke(['check', sourcePath, missing], 2).stderr, /ENOENT/);
  const errors = batchReport(base, [brokenRussian, missing, targetPath, chinese], 2);
  assert.deepEqual(errors.results.map(result => result.status), [1, 2, 2, 0]);
  assert.match(errors.results[1].io_error, /ENOENT/);
  assert.equal(errors.results[2].io_error, 'Invalid UTF-8');
  assert.deepEqual(errors.results[1].diagnostics, []);
  const brokenSource = batchReport(missing, [chinese, russian], 2);
  assert.match(brokenSource.source_io_error, /ENOENT/);
  assert.deepEqual(brokenSource.results, []);
  assert.match(invoke(['check', sourcePath, workspace], 2).stderr, /regular file|EISDIR/);
  assert.match(invoke(['check', sourcePath, targetPath, '--format', 'html'], 2).stderr, /^Usage:/);
  assert.match(invoke(['check-many', sourcePath], 2).stderr, /^Usage:/);
  assert.match(invoke(['check-many', '--format', 'html', sourcePath, targetPath], 2).stderr, /^Usage:/);
  assert.match(invoke(['--help'], 0).stdout, /^Usage:/);
} finally {
  rmSync(sourcePath, { force: true });
  rmSync(targetPath, { force: true });
  rmdirSync(workspace);
}

console.log('Verified 3 broken/repaired scenarios, 32 generated branch mutations, batch reports and CLI input errors.');

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, rmdirSync, writeFileSync } from 'node:fs';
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

function locatedReport(source, target, status) {
  const run = invoke(['check', source, target, '--format', 'json-v2'], status);
  assert.equal(run.stderr, '');
  const result = JSON.parse(run.stdout);
  assert.equal(result.version, 2);
  assert.equal(result.source_path, source);
  assert.equal(result.target_path, target);
  assert.equal(result.status, status);
  return result.diagnostics;
}

const scenarios = [
  ['notifications', 'zh', [['missing_argument', ['role:admin', 'n:other'], ['role:admin', 'n:other']]]],
  ['cart', 'ru', [['missing_argument', ['n:few'], ['n:other']]]],
  ['unicode', 'zh', [['missing_argument', ['渠道:邮件'], ['渠道:邮件']]]],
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
const pickupSource = 'examples/pickup/en.json';
const pickupTarget = 'examples/pickup/zh-broken.json';
const pickup = locatedReport(pickupSource, pickupTarget, 1);
const added = pickup.find(row => row.diagnostic.code === 'extra_branch');
const removed = pickup.find(row => row.diagnostic.code === 'missing_branch');
assert.deepEqual(added.at, { line: 2, column: 38 });
assert.deepEqual(removed.reference_at, { line: 2, column: 38 });
assert.deepEqual(removed.at, { line: 2, column: 21 });
assert.deepEqual(report(pickupSource, pickupTarget, 1), pickup.map(row => row.diagnostic));
const pickupBatch = invoke(['check-many', pickupSource, pickupTarget, '--format', 'json-v2'], 1);
assert.deepEqual(JSON.parse(pickupBatch.stdout).results[0].diagnostics, pickup);

const chinese = 'examples/cart/zh-fixed.json';
const russian = 'examples/cart/ru-fixed.json';
const brokenRussian = 'examples/cart/ru-broken.json';
for (const format of ['text', 'json', 'json-v2']) {
  for (const [command, ...files] of [['check', base, brokenRussian], ['check-many', base, chinese, brokenRussian]]) {
    const before = invoke([command, '--format', format, ...files], 1);
    const after = invoke([command, ...files, '--format', format], 1);
    assert.equal(before.stdout, after.stdout);
    assert.equal(before.stderr + after.stderr, '');
  }
}
for (const args of [
  ['lint'],
  ['lint', base, chinese],
  ['lint', '--format', 'json', base, '--format', 'text'],
  ['lint', base, '--format', 'xml'],
  ['lint-many'],
  ['lint-many', '--format', 'json'],
  ['lint-many', base, '--format', 'json', chinese],
  ['lint-many', '--format', 'json', base, '--format', 'text'],
  ['lint-many', base, '--format', 'xml'],
  ['check-many', base, chinese, '--format'],
  ['check-many', base, '--format', 'json', chinese],
  ['check-many', base, chinese, '--format', 'xml'],
  ['check-many', '--format', 'text', base, chinese, '--format', 'json'],
  ['check', '--format', 'json-v2', base, chinese, '--format', 'json'],
]) {
  const invalid = invoke(args, 2);
  assert.equal(invalid.stdout, '');
  assert.match(invalid.stderr, /^Usage:/);
}

const invoice = 'examples/invoice/en.json';
const brokenInvoice = 'examples/invoice/zh-broken.json';
const fixedInvoice = 'examples/invoice/zh-fixed.json';
const invoiceLine = readFileSync(join(root, brokenInvoice), 'utf8').split('\n')[1];
const invoiceErrors = locatedReport(invoice, brokenInvoice, 2);
assert.equal(invoiceErrors.length, 1);
assert.equal(invoiceErrors[0].diagnostic.code, 'invalid_pattern');
assert.deepEqual(invoiceErrors[0].diagnostic.path, ['role:staff', 'n:other']);
assert.deepEqual(invoiceErrors[0].at, { line: 2, column: [...invoiceLine.split('numbr')[0]].length + 1 });
assert.deepEqual(locatedReport(invoice, fixedInvoice, 0), []);
assert.match(invoke(['check', invoice, brokenInvoice], 2).stdout, /role:staff \/ n:other .*numbr/);
const invoices = batchReport(invoice, [brokenInvoice, fixedInvoice], 2);
assert.deepEqual(invoices.results.map(row => row.status), [2, 0]);
assert.deepEqual(invoices.results[0].diagnostics, [invoiceErrors[0].diagnostic]);

const syntaxError = { ...invoiceErrors[0].diagnostic, side: 'source' };
const syntaxRows = [{ diagnostic: syntaxError, at: invoiceErrors[0].at }];
assert.match(invoke(['lint', brokenInvoice], 2).stdout, /role:staff \/ n:other .*numbr.*:2:90/);
assert.match(invoke(['lint', fixedInvoice], 0).stdout, /^OK:/);
// A syntactically valid translation may still fail a contract comparison.
assert.match(invoke(['lint', brokenRussian], 0).stdout, /^OK:/);
for (const [format, version] of [['json', 1], ['json-v2', 2]]) {
  for (const [path, status] of [[brokenInvoice, 2], [fixedInvoice, 0]]) {
    const run = invoke(['lint', '--format', format, path], status);
    assert.equal(run.stderr, '');
    assert.equal(run.stdout, invoke(['lint', path, '--format', format], status).stdout);
    assert.deepEqual(JSON.parse(run.stdout), {
      version, source_path: path, status,
      diagnostics: status === 0 ? [] : version === 1 ? [syntaxError] : syntaxRows,
    });
  }
}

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

const locationBase = 'examples/locations/en.json';
const brokenLocation = 'examples/locations/zh-broken.json';
const repairedLocation = 'examples/locations/zh-fixed.json';
const located = locatedReport(locationBase, brokenLocation, 1);
assert.deepEqual(located, [{
  diagnostic: report(locationBase, brokenLocation, 1)[0],
  at: { line: 2, column: 16 },
  reference_at: { line: 2, column: 39 },
}]);
assert.deepEqual(locatedReport(locationBase, repairedLocation, 0), []);
assert.match(invoke(['check', locationBase, brokenLocation], 1).stdout, /"examples\/locations\/en\.json":2:39/);
const locatedBatch = JSON.parse(invoke(
  ['check-many', '--format', 'json-v2', locationBase, repairedLocation, brokenLocation], 1,
).stdout);
assert.equal(locatedBatch.version, 2);
assert.equal(locatedBatch.status, 1);
assert.deepEqual(locatedBatch.results[0].diagnostics, []);
assert.deepEqual(locatedBatch.results[1].diagnostics, located);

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

  const prefixes = ['', '中文 ', '🚀 ', '\\n', '\\t\\\\', '\\"', '\\u4E2D', '\\ud83d\\ude80', '🚀\\ud83d\\ude80\\n'];
  // Build legal JSON with independently known raw token positions. Compute the
  // expected columns by counting code points directly in the original lines.
  for (const newline of ['\n', '\r\n', '\r']) {
    const references = [];
    const incomplete = [];
    const positions = [];
    for (const prefix of prefixes) {
      for (const [open, close] of [['{', '}'], ['\\u007b', '\\u007D']]) {
        const index = positions.length;
        const key = `loc.${String(index).padStart(2, '0')}`;
        const sourceLine = `  "${key}": "${prefix}${open}name${close}"`;
        const targetLine = `    "${key}": "${prefix}text"`;
        const line = index + 2;
        references.push(sourceLine);
        incomplete.push(targetLine);
        positions.push([key, 'missing_argument',
          { line, column: [...sourceLine.slice(0, sourceLine.lastIndexOf(open))].length + 1 },
          { line, column: [...targetLine.slice(0, targetLine.indexOf('"', targetLine.indexOf(':')))].length + 2 },
        ]);
      }
    }
    const sourceJson = ['{', references.join(`,${newline}`), '}'].join(newline);
    const targetJson = ['{', incomplete.join(`,${newline}`), '}'].join(newline);
    assert.equal(Object.keys(JSON.parse(sourceJson)).length, positions.length);
    assert.equal(Object.keys(JSON.parse(targetJson)).length, positions.length);
    writeFileSync(sourcePath, `\uFEFF${sourceJson}`);
    writeFileSync(targetPath, targetJson);
    const found = locatedReport(sourcePath, targetPath, 1);
    assert.deepEqual(found.map(row => [row.diagnostic.key, row.diagnostic.code, row.reference_at, row.at]), positions);
  }

  writeFileSync(targetPath, '{"id":"ok","\\u0069d":"duplicate"}');
  assert.deepEqual(report(sourcePath, targetPath, 2).map(d => d.code), ['invalid_catalog']);
  writeFileSync(sourcePath, '{"id":"ok"}');
  writeFileSync(targetPath, '{"id":"{unclosed"}');
  assert.deepEqual(report(sourcePath, targetPath, 2).map(d => d.code), ['invalid_pattern']);
  const syntax = batchReport(sourcePath, [targetPath, sourcePath], 2);
  assert.deepEqual(syntax.results.map(result => result.status), [2, 0]);
  assert.deepEqual(syntax.results[0].diagnostics.map(d => d.code), ['invalid_pattern']);
  writeFileSync(sourcePath, '{');
  const independent = batchReport(sourcePath, [targetPath, base], 2);
  assert.deepEqual(independent.results.map(row => row.diagnostics.map(d => [d.side, d.code])), [
    [['source', 'invalid_catalog'], ['target', 'invalid_pattern']],
    [['source', 'invalid_catalog']],
  ]);
  writeFileSync(sourcePath, '{"id":"ok"}');
  writeFileSync(targetPath, '\uFEFF{\r\n  "id":"😀\\q"\r\n}');
  assert.deepEqual(locatedReport(sourcePath, targetPath, 2).map(row => [row.diagnostic.code, row.at]), [
    ['invalid_catalog', { line: 2, column: 11 }],
  ]);
  writeFileSync(targetPath, Buffer.from([0xc3, 0x28]));
  assert.match(invoke(['check', sourcePath, targetPath], 2).stderr, /Invalid UTF-8/);
  const missing = join(workspace, 'missing');
  // The first file is missing, the second has an ICU error, and the third
  // has invalid UTF-8. A valid file and a repeated input must still run.
  const standalone = [missing, brokenInvoice, targetPath, fixedInvoice, brokenInvoice];
  const lintText = invoke(['lint-many', ...standalone], 2);
  assert.equal(lintText.stderr, '');
  assert.match(lintText.stdout, /ENOENT[\s\S]*numbr[\s\S]*Invalid UTF-8[\s\S]*status 0[\s\S]*numbr/);
  assert.match(lintText.stdout, /Lint status 2 across 5 catalogs/);
  assert.match(invoke(['lint-many', fixedInvoice, brokenRussian], 0).stdout, /Lint status 0/);
  for (const format of ['json', 'json-v2']) {
    const all = invoke(['lint-many', ...standalone, '--format', format], 2);
    assert.equal(all.stderr, '');
    assert.equal(all.stdout, invoke(['lint-many', '--format', format, ...standalone], 2).stdout);
    const batch = JSON.parse(all.stdout);
    assert.equal(batch.version, format === 'json' ? 1 : 2);
    assert.equal(batch.status, 2);
    assert.equal(batch.source_path, undefined);
    assert.deepEqual(batch.results.map(row => row.source_path), standalone);
    assert.deepEqual(batch.results.map(row => row.status), [2, 2, 2, 0, 2]);
    for (const row of batch.results) {
      const single = invoke(['lint', row.source_path, '--format', format], row.status);
      assert.deepEqual({ version: batch.version, ...row }, JSON.parse(single.stdout));
    }
    const good = JSON.parse(invoke(['lint-many', fixedInvoice, '--format', format], 0).stdout);
    assert.deepEqual(good.results, [{ source_path: fixedInvoice, status: 0, diagnostics: [] }]);
    assert.equal(good.status, 0);
    const absent = invoke(['lint', missing, '--format', format], 2);
    assert.equal(absent.stderr, '');
    const failed = JSON.parse(absent.stdout);
    assert.equal(failed.status, 2);
    assert.match(failed.source_io_error, /ENOENT/);
    assert.deepEqual(failed.diagnostics, []);
    const mixed = invoke(['check-many', brokenInvoice, missing, fixedInvoice, missing, '--format', format], 2);
    const { results } = JSON.parse(mixed.stdout);
    assert.deepEqual(results.map(row => row.status), [2, 2, 2]);
    for (const row of results) {
      assert.deepEqual(row.diagnostics, format === 'json' ? [syntaxError] : syntaxRows);
      assert.equal(Boolean(row.io_error), row.target_path === missing);
    }
  }
  for (const [left, right, field, rows] of [
    [brokenInvoice, missing, 'target_io_error', syntaxRows],
    [missing, brokenInvoice, 'source_io_error', invoiceErrors],
  ]) {
    const pair = JSON.parse(invoke(['check', left, right, '--format', 'json-v2'], 2).stdout);
    assert.match(pair[field], /ENOENT/);
    assert.deepEqual(pair.diagnostics, rows);
    const text = invoke(['check', left, right], 2);
    assert.match(text.stderr, /ENOENT/);
    assert.match(text.stdout, /numbr.*:2:90/);
    const legacy = invoke(['check', left, right, '--format', 'json'], 2);
    assert.match(legacy.stderr, /ENOENT/);
    assert.equal(legacy.stdout, '');
  }
  assert.match(invoke(['check', sourcePath, missing], 2).stderr, /ENOENT/);
  const oldFileError = invoke(['check', sourcePath, missing, '--format', 'json'], 2);
  assert.equal(oldFileError.stdout, '');
  assert.match(oldFileError.stderr, /ENOENT/);
  const missingTarget = invoke(['check', sourcePath, missing, '--format', 'json-v2'], 2);
  assert.equal(missingTarget.stderr, '');
  const missingTargetReport = JSON.parse(missingTarget.stdout);
  assert.deepEqual(missingTargetReport, {
    version: 2, source_path: sourcePath, target_path: missing, status: 2,
    diagnostics: [], target_io_error: 'Cannot read file (ENOENT)',
  });
  const bothUnreadable = invoke(['check', missing, targetPath, '--format', 'json-v2'], 2);
  assert.equal(bothUnreadable.stderr, '');
  assert.deepEqual(JSON.parse(bothUnreadable.stdout), {
    version: 2, source_path: missing, target_path: targetPath, status: 2,
    diagnostics: [], source_io_error: 'Cannot read file (ENOENT)', target_io_error: 'Invalid UTF-8',
  });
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

  const displayKey = '中文\u202e\u009b\u2028';
  writeFileSync(sourcePath, '{}');
  writeFileSync(targetPath, JSON.stringify({ [displayKey]: 'text' }));
  for (const args of [['check', sourcePath, targetPath], ['check-many', sourcePath, targetPath]]) {
    const { stdout } = invoke(args, 1);
    assert.match(stdout, /中文\\u\{202e\}\\u\{9b\}\\u\{2028\}/);
    assert.ok(!/[\u202e\u009b\u2028]/u.test(stdout));
  }
  assert.equal(locatedReport(sourcePath, targetPath, 1)[0].diagnostic.key, displayKey);

  const sourceMessages = {};
  const targetMessages = {};
  const branchExpectations = [];
  const branches = ['admin', 'member', 'other'];
  for (const branch of branches) {
    for (const change of ['missing_argument', 'extra_argument', 'argument_type_changed', null]) {
      for (const reverse of [false, true]) {
        const key = `matrix.${String(Object.keys(sourceMessages).length).padStart(2, '0')}`;
        const sourceBody = '{person} {date, date}';
        const changed = {
          missing_argument: '{date, date}',
          extra_argument: `${sourceBody} {extra}`,
          argument_type_changed: '{person} {date, time}',
        }[change] ?? sourceBody;
        sourceMessages[key] = `{role, select, ${branches.map(name => `${name} {${sourceBody}}`).join(' ')}}`;
        const order = reverse ? [...branches].reverse() : branches;
        targetMessages[key] = `{role, select, ${order.map(name => `${name} {${name === branch ? changed : sourceBody}}`).join(' ')}}`;
        if (change) branchExpectations.push([key, `role:${branch}`, change]);
      }
    }
  }
  writeFileSync(sourcePath, JSON.stringify(sourceMessages));
  writeFileSync(targetPath, JSON.stringify(Object.fromEntries(Object.entries(targetMessages).reverse())));
  const matrix = locatedReport(sourcePath, targetPath, 1);
  assert.deepEqual(matrix.map(({ diagnostic }) => [diagnostic.key, diagnostic.path[0], diagnostic.code]), branchExpectations);

  for (const count of [20_000, 20_001]) {
    const catalog = Object.fromEntries(Array.from({ length: count }, (_, index) => [`id${index}`, 'text']));
    writeFileSync(sourcePath, JSON.stringify(catalog));
    const boundary = report(sourcePath, sourcePath, count === 20_000 ? 0 : 2);
    assert.deepEqual(boundary.map(d => d.code), count === 20_000 ? [] : ['invalid_catalog', 'invalid_catalog']);
  }
  const fileLimit = 2 * 1024 * 1024;
  for (const size of [fileLimit, fileLimit + 1]) {
    writeFileSync(sourcePath, `${' '.repeat(size - 2)}{}`);
    const { stdout } = invoke(['check', sourcePath, sourcePath, '--format', 'json-v2'], size === fileLimit ? 0 : 2);
    const result = JSON.parse(stdout);
    assert.deepEqual(result.diagnostics, []);
    if (size > fileLimit) {
      assert.equal(result.source_io_error, 'File exceeds the 2 MiB limit');
      assert.equal(result.target_io_error, result.source_io_error);
    } else {
      assert.equal(result.source_io_error, undefined);
      assert.equal(result.target_io_error, undefined);
    }
  }
  for (const depth of [32, 33]) {
    const message = '{n, select, other {'.repeat(depth) + 'leaf' + '}}'.repeat(depth);
    writeFileSync(sourcePath, JSON.stringify({ depth: message }));
    const boundary = report(sourcePath, sourcePath, depth === 32 ? 0 : 2);
    assert.deepEqual(boundary.map(d => d.code), depth === 32 ? [] : ['invalid_pattern', 'invalid_pattern']);
  }
} finally {
  rmSync(sourcePath, { force: true });
  rmSync(targetPath, { force: true });
  rmdirSync(workspace);
}

console.log('Verified lint, lint-many, mixed input errors, 6 repair scenarios, 32 branch mutations, 24 branch comparisons, 54 coordinates, and CLI limits.');

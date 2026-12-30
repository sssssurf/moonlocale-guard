# Changelog

## 0.11.0

- Add `lint-many` for independent catalog syntax checks. Preserve input order, duplicate paths and per-file errors in text and both JSON formats.
- Store a single variable, format or selector directly in its scope. Verify nested and four-way selects in two additional 20,000-message catalogs under a 64 MiB Node.js old-space limit.
- Check the source package file list against the Git checkout and reproduce the ZIP from extracted files without including local drafts.

## 0.10.0

- Add `lint` for a single JSON catalog, plus the MoonBit `lint` and `PreparedSource::lint` APIs. A valid file exits 0, and syntax or input errors exit 2.
- Preserve syntax errors on the readable side of a failed `check` in text and JSON v2. Batch results for unreadable targets now include source syntax errors. Keep the single-pair JSON v1 file error behavior.
- Parse targets one message at a time and allocate maps only for populated scopes. Exercise 20,000 distinct messages per catalog with plural, select and multi-argument patterns at a 64 MiB Node.js old-space limit.
- Check relative Markdown file links inside the source ZIP and link to the public CI configuration.

## 0.9.0

- Scan strings in place and index JSON escapes every 128 decoded code points. Exercise four 2 MiB single-message inputs under a 64 MiB Node.js old-space limit.
- Point branch changes at keys, selector type changes at formatter names and offset changes at written values. Missing branches and implicit offsets use the enclosing selector as the fallback.
- Compare the packaged API with the Git index and a fresh interface generated from the ZIP. Normalize the known rc1 and rc3 banner difference.

## 0.8.0

- Expose `PreparedSource` as an opaque type with the same constructor and comparison methods for MoonBit rc3 strict checks.
- Keep the active branch path for nested ICU syntax errors and point to the first character of an unsupported formatter. Add a broken and repaired invoice example.
- Identify the first invalid escape or raw control character even when a JSON string is truncated.
- Serialize text and JSON diagnostics incrementally for both CLI commands. Exercise 20,000 findings in a single catalog under a 64 MiB Node.js old-space limit.
- Accept `--format` before or after file paths in either command. Reject repeated, incomplete and misplaced format options with exit code 2.

## 0.7.0

- Report ICU syntax errors from the readable catalog when its counterpart contains invalid JSON.
- Point invalid JSON string diagnostics to the offending character, escape, or end of input.
- Produce identical tracked source ZIPs from clean Linux and Windows checkouts and compare both checksums in CI.

## 0.6.0

- Stream batch results one target at a time and respect stdout backpressure.
- Return exit status `2` if the output pipe closes and the CLI cannot deliver a report.
- Verify 96,000 diagnostics under a 64 MiB Node.js heap in each JSON format.
- Restrict source archives built from a Git checkout to tracked files and rebuild the filtered package before publishing it.

## 0.5.0

- Normalize ICU formatter case and reject invalid positional indices, spaced `offset:` tokens and integers outside the portable exact range.
- Emit structured single-file I/O errors in JSON v2, and escape control characters in human-readable output.
- Regress branch ordering, numeric syntax, file and catalog limits, and JSON error shapes on Linux and Windows.

## 0.4.0

- Accept Unicode argument names and `select` keys under ICU pattern syntax rules, with control-character restrictions.
- Check 63,494 Unicode scalars against Node.js character properties and add a multilingual repair example.
- Rebuild and exercise the CLI directly from the source archive before verifying its public API from a separate module.

## 0.3.0

- Locate diagnostics in the original source and target JSON, including escaped characters and CRLF files.
- Add `--format json-v2` for physical locations and retain version 1 for existing consumers.
- Handle quoted formatter styles and point formatter changes to the changed occurrences.
- Verify the public API from the packaged source in Linux and Windows CI, with source archives and SHA-256 checksums.

## 0.2.0

- Add `check-many` for ordered per-file results and one CI exit status across locales.
- Reuse a prepared MoonBit source catalog across target comparisons.
- Verify batch reports against single-file reports and exercise mixed input errors.
- Document a clean-checkout acceptance walkthrough.

## 0.1.0

- Parse flat JSON translation catalogs and check nested ICU selector scopes.
- Compare application and exact plural branches, format types, offsets, and branch-local arguments.
- Report target and reference positions in text or versioned JSON.
- Add three broken/repaired examples and verify four MoonBit library targets in CI.

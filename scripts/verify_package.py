"""Rebuild the archived CLI and test its public API from another module."""

from hashlib import file_digest
from pathlib import Path
import posixpath
import re
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parent.parent
MODULE = "sssssurf/moonlocale-guard"
INTERFACE = "pkg.generated.mbti"
FILE_LIST = "scripts/package-files.txt"

CONSUMER_TEST = r'''///|
test "load the packaged API and map a missing argument" {
  let source = "{\r\n  \"hello\":\"Hi \\u007b客户名\\u007d\"\r\n}"
  let prepared = @guard.PreparedSource::new(source)
  let target = "{\"hello\":\"你好\"}"
  let results = prepared.check_located(target)
  assert_eq(results.length(), 1)
  assert_eq(results[0].diagnostic.code, "missing_argument")
  assert_eq(results[0].at.map(at => (at.line, at.column)), Some((1, 11)))
  assert_eq(results[0].reference_at.map(at => (at.line, at.column)), Some((2, 15)))
  assert_eq(prepared.check(source).length(), 0)
  let broken = @guard.PreparedSource::new("{\"hello\":\"{role, select, other {{x, numbr}}}\"}")
  let row = broken.check_located(target)[0]
  assert_eq(row.diagnostic.code, "invalid_pattern")
  assert_eq(row.diagnostic.path, ["role:other"])
  assert_eq(row.diagnostic.side, "source")
  assert_eq(broken.lint()[0].diagnostic.path, ["role:other"])
  assert_eq(@guard.lint(target).length(), 0)
  assert_eq(@guard.lint("[]", as_target=true)[0].diagnostic.side, "target")
}
'''


def verify_interface(expected, actual):
    """Compare API declarations, allowing only known generator banner changes."""
    if expected == actual:
        return
    banners = {
        b"// Generated using `moon info`, DON'T EDIT IT",
        b"// Generated file, DON'T EDIT IT",
    }
    expected_header, _, expected_body = expected.partition(b"\n")
    actual_header, _, actual_body = actual.partition(b"\n")
    if expected_header in banners and actual_header in banners and expected_body == actual_body:
        return
    raise RuntimeError("Packaged API differs from pkg.generated.mbti. Run moon info and review the changes.")


def package_files(root):
    names = (root / FILE_LIST).read_text(encoding="utf-8").splitlines()
    if names != sorted(set(names)) or FILE_LIST not in names:
        raise RuntimeError("Expected a sorted, unique package list including itself")
    for name in names:
        if not all(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", part) for part in name.split("/")):
            raise RuntimeError(f"Invalid package path: {name!r}")
    return names


def write_member(archive, name, data):
    # All package members are regular, non-executable source files.
    entry = ZipInfo(name)
    entry.create_system = 3
    entry.external_attr = 0o100644 << 16
    archive.writestr(entry, data)


def repack_sources(root, output):
    """Reconstruct an extracted package without discovering a parent repository."""
    with ZipFile(output, "w") as archive:
        for name in package_files(root):
            path = root / name
            if not path.is_file() or path.resolve() != path:
                raise RuntimeError(f"Missing or redirected package file: {name}")
            write_member(archive, name, path.read_bytes())


def restrict_to_tracked(raw, output):
    """Write the tracked package members in a consistent ZIP format."""
    paths = subprocess.check_output(["git", "ls-files", "--stage", "-z"], cwd=ROOT)
    tracked = {}
    for record in paths.decode("utf-8").split("\0"):
        if not record:
            continue
        metadata, name = record.split("\t", 1)
        mode, _, stage = metadata.split()
        if stage != "0":
            raise RuntimeError(f"Cannot package an unresolved file: {name}")
        tracked[name] = int(mode, 8)

    with ZipFile(raw) as source_archive, ZipFile(output, "w") as filtered:
        names = sorted(name for name in source_archive.namelist() if name in tracked)
        for name in names:
            if tracked[name] != 0o100644:
                raise RuntimeError(f"Unexpected file mode for {name}")
            data = source_archive.read(name)
            if name == INTERFACE:
                indexed = subprocess.check_output(["git", "show", f":{name}"], cwd=ROOT)
                verify_interface(indexed, data)
                data = indexed
            write_member(filtered, name, data)
    return output


def verify_document_links(archive, members):
    """Check relative inline links against the ZIP, even on case-insensitive hosts."""
    for name in sorted(members):
        if not name.endswith(".md"):
            continue
        text = archive.read(name).decode("utf-8")
        for link in re.findall(r"\]\(([^)]+)\)", text):
            url = urlsplit(link)
            if url.scheme or url.netloc or not url.path:
                continue
            target = posixpath.normpath(posixpath.join(posixpath.dirname(name), unquote(url.path)))
            if target not in members:
                raise RuntimeError(f"Missing package link in {name}: {link}")


def main():
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version = re.search(r'^version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"', manifest, re.M)
    if version is None:
        raise RuntimeError("Expected a release version in moon.mod")
    version = version[1]
    build = (ROOT / "_build").resolve()
    build.mkdir(exist_ok=True)
    with TemporaryDirectory(prefix="package-review-", dir=build) as scratch:
        directory = Path(scratch).resolve()
        if directory.parent != build:
            raise RuntimeError("Unexpected package verification directory")
        archive = directory / f"sssssurf-moonlocale-guard-{version}.zip"
        if (ROOT / ".git").exists():
            output = directory / "package-output"
            subprocess.run(["moon", "package", "--frozen", "--target-dir", str(output)], cwd=ROOT, check=True)
            restrict_to_tracked(output / "publish" / archive.name, archive)
        else:
            repack_sources(ROOT, archive)
        extracted = directory / "package"
        with ZipFile(archive) as source_archive:
            required = {"moon.mod", INTERFACE, "README.md", "LICENSE", "docs/acceptance.md", "scripts/smoke.mjs",
                        "scripts/verify_batch.mjs", "scripts/verify_unicode.mjs", "scripts/verify_package.py", FILE_LIST}
            members = {entry.filename for entry in source_archive.infolist() if not entry.is_dir()}
            missing = required - members
            if missing:
                raise RuntimeError(f"Source archive is missing {sorted(missing)}")
            expected = package_files(ROOT)
            if source_archive.namelist() != expected:
                raise RuntimeError(f"Check {FILE_LIST} for missing, extra or duplicate files: "
                                   f"{sorted(set(expected) ^ members)}")
            verify_document_links(source_archive, members)
            source_archive.extractall(extracted)
        # Simulate an assessor adding a local draft before repackaging.
        with TemporaryDirectory(dir=extracted / "docs") as notes:
            (Path(notes) / "draft.md").write_text("local only", encoding="utf-8")
            rebuilt = directory / "repacked.zip"
            repack_sources(extracted, rebuilt)
            if rebuilt.read_bytes() != archive.read_bytes():
                raise RuntimeError("Repacking the extracted sources changed the ZIP")
        interface = extracted / INTERFACE
        packaged_api = interface.read_bytes()
        subprocess.run(["moon", "info", "--target", "js", "--frozen"], cwd=extracted, check=True)
        verify_interface(packaged_api, interface.read_bytes())
        subprocess.run(["moon", "build", "--target", "js", "--release", "--frozen"], cwd=extracted, check=True)
        subprocess.run(["node", "scripts/smoke.mjs"], cwd=extracted, check=True)
        (directory / "moon.work").write_text('members = ["package", "consumer"]\n', encoding="utf-8")
        consumer = directory / "consumer"
        consumer.mkdir()
        (consumer / "moon.mod").write_text(
            f'name = "verify/moonlocale-consumer"\nversion = "0.0.0"\nimport {{ "{MODULE}@{version}", }}\n',
            encoding="utf-8",
        )
        (consumer / "moon.pkg").write_text(f'import {{ "{MODULE}" @guard, }} for "test"\n', encoding="utf-8")
        (consumer / "consumer_test.mbt").write_text(CONSUMER_TEST, encoding="utf-8")
        subprocess.run(["moon", "test", "--target", "js", "--frozen", "."], cwd=consumer, check=True)
        with archive.open("rb") as packed:
            digest = file_digest(packed, "sha256").hexdigest()
        checksum = archive.with_suffix(".zip.sha256")
        checksum.write_text(f"{digest}  {archive.name}\n", encoding="ascii")
        publish = build / "publish"
        publish.mkdir(exist_ok=True)
        archive.replace(publish / archive.name)
        checksum.replace(publish / checksum.name)
    print(f"Archived CLI and packaged consumer passed for {MODULE}@{version}\nSHA-256 {digest}")


if __name__ == "__main__":
    main()

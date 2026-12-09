"""Build the source archive and test its public API from another module."""

from hashlib import file_digest
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parent.parent
MODULE = "sssssurf/moonlocale-guard"

CONSUMER_TEST = r'''///|
test "load the packaged API and map a missing argument" {
  let source = "{\r\n  \"hello\":\"Hi \\u007bname\\u007d\"\r\n}"
  let prepared = @guard.PreparedSource::new(source)
  let target = "{\"hello\":\"你好\"}"
  let results = prepared.check_located(target)
  assert_eq(results.length(), 1)
  assert_eq(results[0].diagnostic.code, "missing_argument")
  assert_eq(results[0].at.map(at => (at.line, at.column)), Some((1, 11)))
  assert_eq(results[0].reference_at.map(at => (at.line, at.column)), Some((2, 15)))
  assert_eq(prepared.check(source).length(), 0)
}
'''


def main():
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    version = re.search(r'^version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"', manifest, re.M)
    if version is None:
        raise RuntimeError("Expected a release version in moon.mod")
    version = version[1]
    subprocess.run(["moon", "package", "--frozen"], cwd=ROOT, check=True)
    build = (ROOT / "_build").resolve()
    archive = build / "publish" / f"sssssurf-moonlocale-guard-{version}.zip"
    with TemporaryDirectory(prefix="package-review-", dir=build) as scratch:
        directory = Path(scratch).resolve()
        if directory.parent != build:
            raise RuntimeError("Unexpected package verification directory")
        with ZipFile(archive) as package:
            required = {"moon.mod", "pkg.generated.mbti", "README.md", "LICENSE", "docs/acceptance.md"}
            missing = required - set(package.namelist())
            if missing:
                raise RuntimeError(f"Source archive is missing {sorted(missing)}")
            package.extractall(directory / "package")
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
    with archive.open("rb") as source:
        digest = file_digest(source, "sha256").hexdigest()
    archive.with_suffix(".zip.sha256").write_text(f"{digest}  {archive.name}\n", encoding="ascii")
    print(f"Packaged consumer passed for {MODULE}@{version}\nSHA-256 {digest}")


if __name__ == "__main__":
    main()

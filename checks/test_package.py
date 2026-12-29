"""Test public APIs from the actual module archive, in an empty workspace.

No login, registry publishing, or network is required. Use Python 3.10+, MoonBit
and Node.js. This tests the development package, not a remote registry install.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def run(*args, cwd):
    result = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, check=True,
                            text=True, encoding="utf-8")
    return result.stdout.strip()


def field(key):
    manifest = (ROOT / "moon.mod").read_text(encoding="utf8")
    hits = re.findall(rf'^{key}\s*=\s*"([^"]+)"', manifest, flags=re.M)
    if len(hits) != 1:
        raise ValueError(f"Expected one {key} field")
    return hits[0]


def unpack(archive, lib):
    expected = {"README.md", "moon.mod", "GUIDE.md",
                "checks/make_cases.py", "checks/check_arrow.py",
                "checks/arrow_ipc.py", "checks/test_package.py",
                "demo/index.html", "demo/app.mjs", "demo/style.css", "demo/build.mjs"}
    if (ROOT / "LICENSE").is_file():
        expected.add("LICENSE")
    for directory in (ROOT, ROOT / "example", ROOT / "example/scale",
                      ROOT / "example/review", ROOT / "example/packed",
                      ROOT / "example/history", ROOT / "example/arrow",
                      ROOT / "demo", ROOT / "stream"):
        for pattern in ("*.mbt", "moon.pkg", "pkg.generated.mbti", "README.md"):
            for file in directory.glob(pattern):
                if file.name == "arrow_wbtest.mbt":
                    raise ValueError("Generate optional PyArrow tests in a different copy.")
                expected.add(file.relative_to(ROOT).as_posix())
    with ZipFile(archive) as z:
        names = z.namelist()
        if len(names) != len(expected) or set(names) != expected:
            raise ValueError(f"Unexpected archive contents: {set(names) ^ expected}")
        for path in sorted(expected):
            data = z.read(path)
            if data != (ROOT / path).read_bytes():
                raise ValueError(f"Archive differs from source: {path}")
            dest = lib / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
    return len(expected)


def main():
    name, version = field("name"), field("version")
    if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_-]+", name):
        raise ValueError("Invalid module name")
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Expected a numeric version")
    if field("readme") != "README.md":
        raise ValueError("Missing module README")
    run("moon", "package", "--frozen", cwd=ROOT)
    archive = ROOT / "_build" / "publish" / f"{name.replace('/', '-')}-{version}.zip"
    with TemporaryDirectory(prefix="runsieve-check-") as temp:
        workspace = Path(temp)
        lib, app = workspace / "lib", workspace / "app"
        count = unpack(archive, lib)
        app.mkdir()
        (workspace / "moon.work").write_text('members = ["lib", "app"]\n', encoding="utf8")
        (app / "moon.mod").write_text(
            'name = "sample/consumer"\nversion = "0.0.1"\n'
            f'import {{\n  "{name}@{version}",\n}}\n', encoding="utf8")
        examples = {
            "scale": [
                "Drop: input=100000000, kept=80000000, temperature_runs=2, label_runs=3",
                "EmitNull: input=100000000, kept=90000000, temperature_runs=3, label_runs=5",
            ],
            "review": [
                "output=1 source=1: missing reading",
                "output=2 source=3: unknown flag",
                "review OK: first=5 final=4 runs=3",
                "same column, different causes:",
                "both: A:101 -> out=0 [value]",
                "case 1: A:102 -> out=1 [raw]",
                "case 2: A:102 -> out=1 [quality]",
                "both: A:103 -> filtered",
                "case 1: B:5 -> out=2 [quality]",
                "case 2: B:5 -> out=2 [raw]",
                "both: B:6 -> reviewed out",
                "both: B:7 -> out=3 [value]",
                "both: B:8 -> out=4 [raw+quality+review]",
            ],
            "history": [
                "same output: true; same fused plan: true",
                "changed histories: 4; first source: 1",
                "changed by rule: 2; first source: 2",
                "review original rows 2 and 4: 30, 50",
                "left: output 1 first forced at stage 1",
                "left: source 2 dropped at stage 1",
                "left: source 4 forced before drop: true",
                "right: output 1 first forced at stage 2",
                "right: source 2 dropped at stage 2",
                "right: source 4 forced before drop: false",
            ],
            "packed": [
                "bitmap: 7 source rows -> 5 outputs -> 4 after review",
                "output=1 <- source=1: missing reading",
                "output=2 <- source=3: unknown flag",
                "source=2 -> dropped; source=5 -> output=3",
            ],
        }
        # One independent caller per example. Use only the public API.
        for folder, expected in examples.items():
            dest = app / folder
            dest.mkdir()
            for path in ("main.mbt", "moon.pkg"):
                (dest / path).write_bytes((lib / "example" / folder / path).read_bytes())
            output = run("moon", "run", f"app/{folder}", "--target", "js",
                         "--release", "--deny-warn", cwd=workspace)
            if output.splitlines() != expected:
                raise ValueError(f"Unexpected {folder} output: {output!r}")
            print(output)
        print(f"OK: {count} archived files; {len(examples)} callers of {name}@{version}")


if __name__ == "__main__":
    main()

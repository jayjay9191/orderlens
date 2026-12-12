"""Check ZIP file names against ordered rules and an optional source inventory."""
import argparse
import json
from pathlib import Path
import stat
import subprocess
import sys
import zipfile


def allowed(rules, paths):
    request = dict(before=[], after=rules, paths=paths)
    cli = Path(__file__).with_name("cli.cjs")
    result = subprocess.run(["node", str(cli), "--check-tree"],
                            input=json.dumps(request), text=True, capture_output=True)
    if result.returncode == 2 and result.stdout.strip():
        raise ValueError("invalid file tree or policy: " + result.stdout.strip())
    if result.returncode not in (0, 1) or not result.stdout.strip():
        raise ValueError("build the JS bridge first, then check rules, paths and limits")
    return set(json.loads(result.stdout)["added"])


def check(policy, archive, source=None):
    with open(policy, encoding="utf-8-sig") as lines:
        rules = [line.removesuffix("\n") for line in lines]
    if not rules:
        raise ValueError("empty policy")
    with zipfile.ZipFile(archive) as package:
        entries = package.infolist()
        if any(f.orig_filename != f.filename or "\\" in f.orig_filename for f in entries):
            raise ValueError("ambiguous ZIP entry name")
        for f in entries:
            # Check the local header against the central directory. No payload read.
            with package.open(f):
                pass
            kind = stat.S_IFMT(f.external_attr >> 16) if f.create_system == 3 else 0
            if kind not in (0, stat.S_IFREG, stat.S_IFDIR) or f.external_attr & 0x08:
                raise ValueError(f"non-file ZIP entry: {f.filename!r}")
            directory = kind == stat.S_IFDIR or bool(f.external_attr & 0x10)
            if (directory and not f.is_dir()) or (f.is_dir() and kind not in (0, stat.S_IFDIR)):
                raise ValueError(f"ambiguous ZIP directory attributes: {f.filename!r}")
        if any(f.is_dir() and f.file_size for f in entries):
            raise ValueError("directory contains data")
        paths = [f.filename for f in entries if not f.is_dir()]
    expected = allowed(rules, [f.filename for f in entries])
    output = dict(files=len(paths))
    if source is not None:
        with open(source, encoding="utf-8-sig") as lines:
            names = [line.removesuffix("\n") for line in lines]
        if any(name.endswith("/") for name in names):
            raise ValueError("source inventory must list files")
        expected = allowed(rules, names)
        output["missing"] = sorted(expected.difference(paths))
    output["unexpected"] = [p for p in paths if p not in expected]
    print(json.dumps(output))
    return int(bool(output["unexpected"] or output.get("missing")))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("policy")
    parser.add_argument("archive")
    parser.add_argument("--source", help="one source path per line, e.g. git ls-files output")
    args = parser.parse_args()
    try:
        sys.exit(check(args.policy, args.archive, args.source))
    except (ValueError, OSError, RuntimeError, zipfile.BadZipFile) as error:
        print(error, file=sys.stderr)
        sys.exit(2)

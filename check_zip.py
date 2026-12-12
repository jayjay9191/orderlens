"""Check ZIP file names against ordered rules and an optional source inventory."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import zipfile


def allowed(rules, paths):
    if not paths or len(set(paths)) != len(paths) or any(
        part in (".", "..") for path in paths for part in path.split("/")
    ):
        raise ValueError("empty inventory, duplicate file or ambiguous path")
    request = dict(before=[], after=rules, paths=paths)
    cli = Path(__file__).with_name("cli.cjs")
    result = subprocess.run(["node", str(cli), "--check-manifest"],
                            input=json.dumps(request), text=True, capture_output=True)
    if result.returncode not in (0, 1) or not result.stdout.strip():
        raise ValueError("build the JS bridge first, then check rules, paths and limits")
    return set(json.loads(result.stdout)["added"])


def check(policy, archive, source=None):
    with open(policy, encoding="utf-8") as lines:
        rules = [line.removesuffix("\n") for line in lines]
    if not rules:
        raise ValueError("empty policy")
    with zipfile.ZipFile(archive) as package:
        entries = package.infolist()
        if any(f.orig_filename != f.filename or "\\" in f.orig_filename for f in entries):
            raise ValueError("ambiguous ZIP entry name")
        paths = [f.filename for f in entries if not f.is_dir()]
    expected = allowed(rules, paths)  # Validate archive paths even when a source list is given.
    output = dict(files=len(paths))
    if source is not None:
        with open(source, encoding="utf-8-sig") as lines:
            expected = allowed(rules, [line.removesuffix("\n") for line in lines])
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
    except (ValueError, OSError, zipfile.BadZipFile) as error:
        print(error, file=sys.stderr)
        sys.exit(2)

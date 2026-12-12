"""Check actual file names against a first-match policy. Never extracts files."""
import json
from pathlib import Path
import subprocess
import sys
import zipfile


def check(policy, archive):
    rules = Path(policy).read_text(encoding="utf-8").splitlines()
    with zipfile.ZipFile(archive) as package:
        paths = [f.filename for f in package.infolist() if not f.is_dir()]
    if not rules or len(set(paths)) != len(paths) or any(
        part in (".", "..") for path in paths for part in path.split("/")
    ):
        raise ValueError("empty policy, duplicate file or ambiguous path")
    request = dict(before=rules, after=["+**"], paths=paths)
    cli = Path(__file__).with_name("cli.cjs")
    result = subprocess.run(["node", str(cli), "--check-manifest"],
                            input=json.dumps(request), text=True, capture_output=True)
    if result.returncode not in (0, 1) or not result.stdout.strip():
        raise ValueError("build the JS bridge first, then check rules, paths and limits")
    report = json.loads(result.stdout)
    if not report or not paths:
        raise ValueError("empty or invalid inventory")
    print(json.dumps(dict(files=len(paths), unexpected=report["added"])))
    return int(bool(report["added"]))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(2)
    try:
        sys.exit(check(*sys.argv[1:]))
    except (ValueError, OSError, zipfile.BadZipFile) as error:
        print(error, file=sys.stderr)
        sys.exit(2)

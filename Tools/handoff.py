"""Verify a fresh GitHub Actions evidence download against a reviewed Git commit."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from verify_live import SCREENS_LIVE, validate_live
from verify_evidence import check_results, SCREENS


def verify(root, commit, allowed):
    found=set()
    if not re.fullmatch("[a-f0-9]{40}",commit):
        raise ValueError("Expected a full Git commit")
    for row in (root/"SHA256SUMS.txt").read_text("utf8").splitlines():
        digest, sep, name = row.partition("  ./")
        if not sep or name not in allowed or name in found:
            raise ValueError("Unexpected artifact")
        path = root/name
        path.resolve(strict=True).relative_to(root.resolve())
        if path.is_symlink() or not path.is_file() or not path.stat().st_size:
            raise ValueError("Invalid file")
        with path.open("rb") as f:
            if digest != hashlib.file_digest(f,"sha256").hexdigest():
                raise ValueError("Digest mismatch")
        found.add(name)
    if found!=allowed:
        raise ValueError("Missing files")
    if (root/"status.txt").read_text("utf8").splitlines()!=["phase=complete","exit=0"]:
        raise ValueError("Release validation incomplete")
    if (root/"revision.txt").read_text("utf8").splitlines()[0]!="commit="+commit:
        raise ValueError("Build mismatch")


def validate(root, commit):
    allowed = {"revision.txt","status.txt","navigation.mov","summary.json","tests.json"}
    allowed.update("screens/"+label+".png" for label in SCREENS)
    labels=SCREENS
    if (root/"live.json").exists():
        live=json.loads((root/"live.json").read_text("utf8"))
        if live["commit"]!=commit:raise ValueError("live commit mismatch")
        validate_live(live["results"])
        allowed.update(["live.json","live.mov"])
        allowed.update("screens/"+name+".png" for name in SCREENS_LIVE)
        labels=SCREENS+SCREENS_LIVE
    verify(root,commit,allowed)
    summary,tree = [json.loads((root/f).read_text("utf8")) for f in ("summary.json","tests.json")]
    check_results(summary,tree)
    for label in labels:
        with (root/"screens"/(label+".png")).open("rb") as png:
            if png.read(8)!=b"\x89PNG\r\n\x1a\n":
                raise ValueError(label)
    print(f"{len(allowed)} verified files, {summary['passedTests']} tests, Release complete")


if __name__=="__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root",type=Path)
    parser.add_argument("commit")
    args = parser.parse_args()
    validate(args.root,args.commit)

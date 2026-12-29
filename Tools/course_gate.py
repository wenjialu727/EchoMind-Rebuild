"""Local S40/S41 completeness checks. Humans must still review each artifact."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

LIMITS = {"cold":2000,"lookup":500,"answer":500,"cancel":300}
REQUIRED = ("rubric","clean-install","simulator","live-ai","https-trace","ocr-comparison",
            "audio-rights","audio-playback","offline-restart","voiceover","device-layout",
            "usability-a","usability-b","performance","raw-traces","privacy-review","licenses","cr-matrix")


def rates(raw):
    output = {}
    for key,limit in LIMITS.items():
        samples = raw.get(key) if isinstance(raw,dict) else None
        if not isinstance(samples,list) or len(samples)<20 or any(
                type(n) not in (int,float) or not 0<n<=86400000 for n in samples):
            raise ValueError(key)
        output[key] = sorted(samples)[math.ceil(.95*len(samples))-1]
        if output[key]>limit:
            raise ValueError(key)
    return output


def check(root, manifest, revision):
    errors,seen = [],set()
    if not re.fullmatch("[a-f0-9]{40}",revision) or manifest.get("revision")!=revision:
        errors.append("revision")
    for key in REQUIRED:
        try:
            item = manifest["proof"][key]
            rel = Path(item["path"])
            path = (root/rel).resolve(strict=True)
            path.relative_to(root.resolve())
            if rel.is_absolute() or ".." in rel.parts or not path.is_file() or not path.stat().st_size:
                raise ValueError()
            with path.open("rb") as f:
                digest = hashlib.file_digest(f,"sha256").hexdigest()
            if digest in seen or digest!=item["sha256"]:
                raise ValueError()
            seen.add(digest)
            if key=="performance":
                rates(json.loads(path.read_text("utf8")))
        except (OSError,KeyError,ValueError,TypeError,RuntimeError):
            errors.append(key)
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folder",type=Path)
    parser.add_argument("revision")
    args = parser.parse_args()
    manifest = args.folder/"manifest.json"
    errors = check(args.folder,json.loads(manifest.read_text("utf8")) if manifest.exists() else {},args.revision)
    if errors:
        print("BLOCKED",*errors)
        raise SystemExit(1)
    print("Files and timing thresholds checked. Manual review required.")

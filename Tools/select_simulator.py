"""Pick a compatible iPhone type without modifying existing simulators."""
import json
from pathlib import Path
import sys


def version(value):
    parts = tuple(int(n) for n in value.split("."))
    return (parts + (0, 0, 0))[:3]


def select(data, layout):
    wanted = {
        "regular": ["iPhone-16", "iPhone-15", "iPhone-17", "iPhone-16-Pro", "iPhone-14"],
        "compact": ["iPhone-SE-3rd-generation", "iPhone-13-mini", "iPhone-12-mini"],
    }[layout]
    available = [r for r in data["runtimes"]
                 if r.get("isAvailable") and ".iOS-" in r["identifier"] and version(r["version"]) >= (17, 0, 0)]
    for runtime in sorted(available, key=lambda r: version(r["version"]), reverse=True):
        supported = {d["identifier"] for d in runtime.get("supportedDeviceTypes", [])}
        for suffix in wanted:
            for device in data["devicetypes"]:
                identifier = device["identifier"]
                if not identifier.endswith("." + suffix) or (supported and identifier not in supported):
                    continue
                lower = version(device.get("minRuntimeVersionString", "0"))
                upper = version(device.get("maxRuntimeVersionString", "999"))
                if lower <= version(runtime["version"]) <= upper:
                    return identifier, runtime["identifier"]
    raise ValueError("No compatible iOS 17+ device for " + layout)


if __name__ == "__main__":
    print(*select(json.loads(Path(sys.argv[1]).read_text()), sys.argv[2]))

#!/usr/bin/env python3
import json
import pathlib
import sys

data = json.loads(pathlib.Path(sys.argv[1]).read_text())
files = {}
for unit in data["data"]:
    for file in unit["files"]:
        if "/Sources/KeySwitchCore/" in file["filename"]:
            files[file["filename"]] = file["summary"]["lines"]
covered = sum(x["covered"] for x in files.values())
total = sum(x["count"] for x in files.values())
if not total:
    raise SystemExit("Core coverage missing")
percent = 100 * covered / total
print(f"KeySwitchCore line coverage: {covered}/{total} = {percent:.2f}%")
if percent < 85:
    raise SystemExit("Core coverage below 85%")

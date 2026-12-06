#!/usr/bin/env python3
"""Compare two asset-dump/1 files. Numbers match within a tolerance (or two millionths of their size, a float's
precision); a local rotation also matches its negation, the same rotation. Everything else must be equal."""
import argparse
import fnmatch
import json
import math
import sys


def walk(a, b, path, tolerance, out):
    numbers = (int, float)
    if isinstance(a, numbers) and isinstance(b, numbers) and not isinstance(a, bool) and not isinstance(b, bool):
        if a != b and not (math.isnan(a) and math.isnan(b)) and not abs(a - b) <= max(tolerance, 2e-6 * abs(a)):
            out.append((path, a, b))
    elif isinstance(a, dict) and isinstance(b, dict):
        for key in list(a) + [k for k in b if k not in a]:
            if key not in a or key not in b:
                out.append((f"{path}/{key}", "present" if key in a else "absent", "present" if key in b else "absent"))
            else:
                walk(a[key], b[key], f"{path}/{key}", tolerance, out)
    elif isinstance(a, list) and isinstance(b, list):
        if path.endswith("/m_LocalRotation") and len(a) == len(b) == 4:
            if all(abs(x + y) <= tolerance for x, y in zip(a, b)):
                return
        if len(a) != len(b):
            out.append((path, f"{len(a)} items", f"{len(b)} items"))
        else:
            for i, (x, y) in enumerate(zip(a, b)):
                walk(x, y, f"{path}[{i}]", tolerance, out)
    elif type(a) is not type(b) or a != b:
        out.append((path, a, b))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline")
    parser.add_argument("candidate")
    parser.add_argument("--tolerance", type=float, default=1e-5)
    parser.add_argument("--limit", type=int, default=60, help="differences printed; 0 prints all")
    parser.add_argument("--ignore", action="append", default=[], help="file path pattern left out of both sides")
    parser.add_argument("--ignore-guid", action="store_true", help="two folders: asset GUIDs differ by design")
    args = parser.parse_args()
    with open(args.baseline, encoding="utf-8") as f:
        baseline = json.load(f)
    with open(args.candidate, encoding="utf-8") as f:
        candidate = json.load(f)
    for side in (baseline, candidate):
        side["files"] = {p: f for p, f in side["files"].items() if not any(fnmatch.fnmatch(p, i) for i in args.ignore)}
        if args.ignore_guid:
            for f in side["files"].values():
                f.pop("guid", None)
    differences = []
    # The root folder is not compared: paths inside it are already written as $root.
    walk(baseline["files"], candidate["files"], "", args.tolerance, differences)
    for path, a, b in differences[: args.limit or None]:
        print(f"{path}: {str(a)[:120]} -> {str(b)[:120]}")
    print(f"{len(differences)} difference(s), {len(baseline['files'])} files in the baseline")
    return 1 if differences else 0


if __name__ == "__main__":
    sys.exit(main())

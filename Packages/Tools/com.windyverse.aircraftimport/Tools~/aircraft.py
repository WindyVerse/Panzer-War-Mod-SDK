#!/usr/bin/env python3
"""Aircraft import, the part outside the editor.

aircraft.py check <spec>                        spec and sources, writes nothing
aircraft.py stage <spec> [--overwrite]          copy the sources into the aircraft folder
aircraft.py profile <spec>                      staged dumps -> Data/Profile.json and audit.txt
aircraft.py plan-import <spec>                  texture / model settings and materials, for AircraftBuild.Apply
aircraft.py inspect-args <spec>               parameters for AircraftInspect.Model, after the import is applied
aircraft.py plan-build <spec> --inspect <json>  art, hit box, dynamics prefab and data assets

Manifests go to <folder>/<Name>.import.manifest.json and .build.manifest.json unless -o says otherwise; the build
manifest is also what AircraftImport (Profile, Validate, Pack, Thumbnail, Register) reads.

profile needs dotnet and the offline importer (Tools/AeroLab above the spec, --aerolab or %AEROLAB%).

--root builds into another asset folder; --project names the Unity project (default: the project that lists the
folder's package, Projects/DE in the client). Template assets come from that project (aircraft_import/templates.json)."""
import argparse
import hashlib
import json
import os
import sys

from aircraft_import import VERSION, build, check, cockpit, import_plan, profile, stage, templates
from aircraft_import.spec import Project, Spec, SpecError


def manifest(spec, ops, report, inputs=None, expect=None):
    with open(spec.path, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    return {"format": "aircraft-build/1", "requires": {"executor": 1},
            "generator": {"name": "aircraft_import", "version": VERSION, "specSha256": digest, **(inputs or {})},
            "root": spec.folder, "ops": ops, "report": report, **({"expect": expect} if expect else {})}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command",
                        choices=["check", "stage", "profile", "plan-import", "inspect-args", "plan-build"])
    parser.add_argument("spec")
    parser.add_argument("--project")
    parser.add_argument("--root", help="asset folder to build into instead of the spec's")
    parser.add_argument("--overwrite", action="store_true", help="stage: replace copies whose content changed")
    parser.add_argument("--dry-run", action="store_true", help="stage: report only")
    parser.add_argument("-o", "--out", help="plan-*: the manifest file")
    parser.add_argument("--inspect", help="plan-build: the AircraftInspect.Model output")
    parser.add_argument("--previous", help="inspect-args: take the values to keep from this folder, not the target")
    parser.add_argument("--aerolab", help="profile: the offline importer's project file (AeroLab.csproj)")
    args = parser.parse_args()
    try:
        spec = Spec(args.spec, args.root)
        project = Project(args.project) if args.project else Project.find(os.path.dirname(spec.path), spec.folder)
        if args.command != "profile":
            templates.use(project)
        if args.command == "check":
            plan = stage.sources(spec)
            body = check.body(spec)
            problems = plan.problems + body + ([] if body else check.parked(spec))
            if not plan.problems:
                print("\n".join(stage.run(spec, project, dry=True)))
            print("\n".join(f"  PROBLEM {p}" for p in problems))
            print(f"{spec.name}: {len(problems)} problem(s)" if problems else
                  f"ok {spec.name}: spec and sources check out (node names are checked by plan-build)")
            return 1 if problems else 0
        if args.command == "stage":
            lines = stage.run(spec, project, args.overwrite, args.dry_run)
            print(f"ok staged {spec.name} into {spec.folder}")
            print("\n".join(lines))
            return 0
        if args.command == "profile":
            lines = profile.run(spec, project, args.aerolab)
            print(f"ok {spec.name}: {spec.folder}/Data/Profile.json")
            print("\n".join(lines))
            return 0
        if args.command == "inspect-args":
            request = build.inspect_request(spec, args.previous)
            print(json.dumps(request, indent=1))
            return 0
        inputs, expect = {}, None
        kind = "import" if args.command == "plan-import" else "build"
        out = args.out or project.file(f"{spec.folder}/{spec.short_name}.{kind}.manifest.json")
        if args.command == "plan-import":
            ops, report = import_plan.plan(spec, project)
            for position in cockpit.positions(spec):
                extra, lines = cockpit.import_ops(spec, project, position)
                ops, report = ops + extra, report + lines
        else:
            if not args.inspect:
                parser.error("plan-build needs --inspect")
            with open(args.inspect, "rb") as f:
                data = f.read()
            inspect = json.loads(data)
            expected = build.inspect_request(spec)["model"]
            if inspect.get("format") != "aircraft-inspect/1" or inspect.get("model") != expected:
                raise SpecError(f"{args.inspect} is not an inspection of {expected}")
            inputs["inspectSha256"] = hashlib.sha256(data).hexdigest()
            info = import_plan.load_model_info(spec, project)
            ops, report = build.plan(spec, project, info, inspect)
            expect = build.expect(spec, project, info)
        os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
        with open(out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(manifest(spec, ops, report, inputs, expect), f, separators=(",", ":"), ensure_ascii=False)
            f.write("\n")
        print("\n".join(report))
        print(f"{len(ops)} ops -> {out}")
        return 0
    except SpecError as e:
        print(e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

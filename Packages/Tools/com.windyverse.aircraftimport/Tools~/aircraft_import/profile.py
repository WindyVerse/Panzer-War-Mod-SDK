"""The realistic profile, outside the editor: the staged dumps, flight model file and tables become Data/Profile.json and
audit.txt. The importer is Tools/AeroLab/il2/il2_profile.py in the client repository; it takes the profile types and
the wheel contact paths from the offline AeroLab tool next to it. The editor's AircraftImport.Profile reads the JSON
back after writing the assets. An aircraft whose data did not come from the reference dumps brings its own
Data/Profile.json instead."""
import json
import os
import subprocess
import sys
import tempfile

from .spec import SpecError

PROJECT = os.path.join("Tools", "AeroLab", "AeroLab.csproj")


def _importer(start, given):
    """The importer's project file: the one given, %AEROLAB%, or Tools/AeroLab above the spec."""
    for candidate in (given, os.environ.get("AEROLAB")):
        if candidate:
            if not os.path.isfile(candidate):
                raise SpecError(f"no AeroLab project at {candidate}")
            return candidate
    current = os.path.abspath(start)
    while True:
        candidate = os.path.join(current, PROJECT)
        if os.path.isfile(candidate):
            return candidate
        parent = os.path.dirname(current)
        if parent == current:
            raise SpecError(f"the profile importer ({PROJECT}) is not above {start}: pass --aerolab, or write "
                            "Data/Profile.json for this aircraft yourself")
        current = parent


def _clean(importer, arguments):
    """il2_profile.py next to the AeroLab project: the dumps cleaned into the profile's types."""
    script = os.path.join(os.path.dirname(importer), "il2", "il2_profile.py")
    result = subprocess.run([sys.executable, script] + arguments, capture_output=True, text=True, encoding="utf-8",
                            errors="replace")
    return result.returncode, [line for line in (result.stdout + result.stderr).splitlines() if line.strip()]


# IL-2's damage part names in its part order (objects/air/Aircraft.java partNames, :189 onwards); NullPart excluded.
PARTS = ("AroneL", "AroneR", "CF", "Engine1", "Engine2", "Engine3", "Engine4", "GearC2", "FlapR", "GearL2", "GearR2",
         "Keel1", "Keel2", "Nose", "Oil", "Rudder1", "Rudder2", "StabL", "StabR", "Tail1", "Tail2", "Tank1", "Tank2",
         "Tank3", "Tank4", "Turret1B", "Turret2B", "Turret3B", "Turret4B", "Turret5B", "Turret6B", "VatorL", "VatorR",
         "WingLIn", "WingLMid", "WingLOut", "WingRIn", "WingRMid", "WingROut", "Flap01", "Flap02", "Flap03", "Flap04")


def part_of(chunk):
    """The part a model chunk belongs to: the first part name the chunk name starts with (Aircraft.part, :295-309)."""
    return next((p for p in PARTS if chunk.startswith(p)), "")


def module_links(spec):
    """One link per damage module of the spec, and per damage-tool module with link keys: the part its chunk belongs
    to unless il2Part says otherwise ("none" for no part), the engine (engine), tank place (fuelTankIndex), oil system
    (oilEngineIndex) and propeller governor (governorEngineIndex) it stands for."""
    links = []
    for modules in (spec.data.get("modules"), spec.data.get("extraModules"), spec.damage_links()):
        for m in modules or []:
            chunk = m.get("chunk")
            name = m.get("name") or chunk.replace("_D0", "")
            part = m.get("il2Part", part_of(chunk) if chunk else "")
            links.append({"moduleName": name, "part": "" if part == "none" else part,
                          "engineIndex": m.get("engine", -1), "tankIndex": m.get("fuelTankIndex", -1),
                          "oilEngineIndex": m.get("oilEngineIndex", -1),
                          "governorEngineIndex": m.get("governorEngineIndex", -1)})
    return links


def run(spec, project, aerolab=None):
    folder = project.file(spec.folder)
    staged = os.path.join(folder, "IL2", spec.model_stem)
    dumps = [staged + suffix for suffix in (".bytes", ".power.bytes", "-gear.bytes")]
    fmd = staged + ".fmd"
    missing = [path for path in dumps + [fmd] if not os.path.isfile(path)]
    if missing:
        raise SpecError("Profile refused, stage first:\n  " + "\n  ".join(f"missing {path}" for path in missing))
    importer = _importer(os.path.dirname(spec.path), aerolab)
    out = os.path.join(folder, "Data")
    arguments = ["import"] + dumps + ["--fmd", fmd]
    for option, suffix in (("--engines", "-engines.json"), ("--contacts", "-contacts.json"),
                           ("--cockpit", "-controls.json"), ("--damage", "-damage.json")):
        if os.path.isfile(staged + suffix):
            arguments += [option, staged + suffix]
    links = None
    if os.path.isfile(staged + "-damage.json"):
        # Outside the aircraft folder: an intermediate, not an asset.
        handle, links = tempfile.mkstemp(suffix="-links.json")
        with os.fdopen(handle, "w", encoding="utf-8", newline="\n") as f:
            json.dump(module_links(spec), f, indent=1)
        arguments += ["--module-links", links]
    code, lines = _clean(importer, arguments + ["--out", out, "--aerolab", importer])
    if links:
        os.remove(links)
    if code != 0:
        raise SpecError("Profile import failed:\n  " + "\n  ".join(lines))
    return [line if line.startswith("  ") else "  " + line for line in lines]

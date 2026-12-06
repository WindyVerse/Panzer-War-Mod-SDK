"""Which source files go into the aircraft folder, one adapter per modelling source."""
import json
import os
import struct
import zipfile

from pathlib import Path

from . import templates
from .spec import SpecError


class Plan:
    def __init__(self):
        self.files = []  # (target relative to the folder, description of the source, reader)
        self.problems = []

    def copy(self, source, target):
        if not source or not os.path.isfile(source):
            self.problems.append(f"source file missing: {source} (for {target})")
            return
        self.files.append((target, source, lambda: _bytes(source)))

    def copy_folder(self, source, target):
        if not source or not os.path.isdir(source):
            self.problems.append(f"source folder missing: {source}")
            return
        for name in sorted(os.listdir(source)):
            full = os.path.join(source, name)
            if os.path.isfile(full):
                self.copy(full, f"{target}/{name}")

    def entry(self, archive, name, target):
        if not os.path.isfile(archive):
            self.problems.append(f"source file missing: {archive}")
            return
        with zipfile.ZipFile(archive) as z:
            if name not in z.namelist():
                self.problems.append(f"{archive} has no {name}")
                return
        self.files.append((target, f"{archive}:{name}", lambda: _entry(archive, name)))


def _bytes(path):
    with open(path, "rb") as f:
        return f.read()


def _entry(archive, name):
    with zipfile.ZipFile(archive) as z:
        return z.read(name)


def hidden_nodes(glb):
    """The exporter marks hidden chunks with extras.hidden; the FBX carries the flag only as a user property."""
    data = _bytes(glb)
    if len(data) < 20 or data[:4] != b"glTF" or data[16:20] != b"JSON":
        raise SpecError(f"{glb} is not a binary glTF")
    gltf = json.loads(data[20:20 + struct.unpack_from("<I", data, 12)[0]])
    hidden = []
    for node in gltf.get("nodes", []):
        name = node.get("name")
        if name is not None and node.get("extras", {}).get("hidden") is True and name not in hidden:
            hidden.append(name)
    return hidden



def gltf_nodes(glb):
    """[{name, mesh, hidden}] of a binary glTF's named nodes."""
    data = _bytes(glb)
    if len(data) < 20 or data[:4] != b"glTF" or data[16:20] != b"JSON":
        raise SpecError(f"{glb} is not a binary glTF")
    gltf = json.loads(data[20:20 + struct.unpack_from("<I", data, 12)[0]])
    return [{"name": n["name"], "mesh": "mesh" in n, "hidden": n.get("extras", {}).get("hidden") is True}
            for n in gltf.get("nodes", []) if n.get("name") is not None]

def _json(value):
    return (json.dumps(value, indent=2, ensure_ascii=False) + "\n").encode("utf-8")


def stage_kits(rows, directory, plan):
    """Bind every row naming a kit ("kit": "<kind>/<name>/<material>", see templates.py) to the kit's material: the
    row must equal it apart from its slot name, and its images go to the shared library once for every aircraft."""
    directory = Path(directory)
    tables = {}
    for row in rows:
        reference = row.get("kit")
        if reference is None:
            continue
        folder, library, material = templates.active().kit(reference)
        kit = directory.parent / folder
        if folder not in tables:
            table = kit / "materials.json"
            if not table.is_file():
                raise SpecError(f"missing kit {table}")
            tables[folder] = {r["name"]: r for r in json.loads(table.read_bytes())}
        canonical = tables[folder].get(material)
        if canonical is None:
            raise SpecError(f"{material} is missing from {kit}/materials.json")
        expected = dict(canonical, name=row["name"], kit=reference)
        staged = dict(expected)
        for key in ("texture", "normal", "mask"):
            if key not in canonical:
                continue
            image = (kit / canonical[key]).resolve()
            if not image.is_relative_to(kit.resolve()):
                raise SpecError(f"{image} outside {kit}")
            expected[key] = Path(os.path.relpath(image, directory)).as_posix()
            target = f"{library}/{canonical[key]}"
            plan.copy(str(image), target)
            staged[key] = target
        if row != expected:
            raise SpecError(f"{row['name']} disagrees with {kit}/materials.json: bind the kit again")
        row.update(staged)


def il2(spec):
    """il2_export.py + glb_to_fbx.py output, the reference snapshot's ref/params and the contact / control tables."""
    s, plan = spec.source, Plan()
    kind, stem = s["type"], spec.model_stem
    export = spec.resolve(s["export"])
    module_visuals = os.path.join(export, "XRayModules", "XRayModules.fbx")
    if os.path.isfile(module_visuals):
        plan.copy(module_visuals, "Art/XRayModules.fbx")
    if s.get("paint"):
        summary = os.path.join(export, kind + ".export.json")
        if os.path.isfile(summary):
            with open(summary, encoding="utf-8-sig") as file:
                exported = {r["name"]: r.get("texture") for r in json.load(file)["materials_table"]}
            for name, texture in s["paint"].items():
                if (exported.get(name) or "").replace("\\", "/").lower() != texture.replace("\\", "/").lower():
                    plan.problems.append(f"{name}: paint differs from {summary}; re-export the model with --spec")
        else:
            plan.problems.append(f"source file missing: {summary} (paint verification)")
    plan.copy(os.path.join(export, kind + ".fbx"), f"Art/{spec.model_file}")
    plan.copy_folder(os.path.join(export, "Textures"), "Art/Textures")
    materials, glb = os.path.join(export, "materials.json"), os.path.join(export, kind + ".glb")
    if os.path.isfile(materials) and os.path.isfile(glb):
        with open(materials, encoding="utf-8-sig") as f:
            rows = json.load(f)
        stage_kits(rows, export, plan)
        plan.files.append((f"Art/{stem}.model.json", f"{materials} + hidden nodes of {glb}",
                           lambda: _json({"materials": rows, "hidden": hidden_nodes(glb)})))
    else:
        plan.problems.append(f"source file missing: {materials} or {glb}")
    for key, suffix, target in (("parameters", ".txt", ".bytes"), ("powertrain", ".power", ".power.bytes"),
                                ("gear", "-gear.txt", "-gear.bytes")):
        destination = f"IL2/{stem}{target}"
        if s.get(key):
            plan.copy(spec.resolve(s[key]), destination)
        else:
            params = os.path.join(spec.resolve(s["reference"]), "ref", "params")
            if key == "gear":
                # The loose gear file in the snapshot holds only the wheel-well clips.
                plan.entry(os.path.join(params, "retractable-gears.zip"), kind + suffix, destination)
            else:
                plan.copy(os.path.join(params, kind + suffix), destination)
    plan.copy(spec.resolve(s["flightModel"]), f"IL2/{stem}.fmd")
    plan.copy(spec.resolve(s["contacts"]), f"IL2/{stem}-contacts.json")
    for key in ("controls", "damage", "engines"):
        if s.get(key) is not None:
            plan.copy(spec.resolve(s[key]), f"IL2/{stem}-{key}.json")
    return plan


def generic(spec):
    """Any other source that follows the model conventions; the author writes the model info table."""
    s, plan = spec.source, Plan()
    stem = spec.model_stem
    plan.copy(spec.resolve(s["model"]), f"Art/{spec.model_file}")
    model_info = Path(spec.resolve(s["modelInfo"]))
    if model_info.is_file():
        info = json.loads(model_info.read_bytes())
        stage_kits(info["materials"], model_info.parent, plan)
        plan.files.append((f"Art/{stem}.model.json", str(model_info), lambda: _json(info)))
    else:
        plan.problems.append(f"source file missing: {model_info}")
    if s.get("textures") is not None:
        plan.copy_folder(spec.resolve(s["textures"]), "Art/Textures")
    if s.get("parameters") is not None:
        plan.copy(spec.resolve(s["parameters"]), f"IL2/{stem}.bytes")
        plan.copy(spec.resolve(s.get("powertrain")), f"IL2/{stem}.power.bytes")
        plan.copy(spec.resolve(s.get("gear")), f"IL2/{stem}-gear.bytes")
        plan.copy(spec.resolve(s.get("flightModel")), f"IL2/{stem}.fmd")
    for key in ("contacts", "controls", "damage", "engines"):
        if s.get(key) is not None:
            plan.copy(spec.resolve(s[key]), f"IL2/{stem}-{key}.json")
    return plan


def sources(spec):
    from . import cockpit

    plan = il2(spec) if spec.is_il2 else generic(spec)
    cockpit.stage(spec, plan)
    return plan


def run(spec, project, overwrite=False, dry=False):
    """Copies the plan into the folder. Bytes only: an existing .meta stays, so the asset keeps its GUID."""
    plan = sources(spec)
    if plan.problems:
        raise SpecError("Stage refused, nothing written:\n  " + "\n  ".join(plan.problems))
    lines = []
    for target, source, read in plan.files:
        path = project.file(target if target.startswith("Packages/") else f"{spec.folder}/{target}")
        data = read()
        if not os.path.isfile(path):
            state = "new"
        else:
            state = "same" if _bytes(path) == data else "differs"
        if not dry and (state == "new" or (state == "differs" and overwrite)):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(data)
            state = "new" if state == "new" else "updated"
        elif state == "differs":
            state = "differs (kept; --overwrite replaces it)"
        lines.append(f"  {state}  {target}")
    return lines

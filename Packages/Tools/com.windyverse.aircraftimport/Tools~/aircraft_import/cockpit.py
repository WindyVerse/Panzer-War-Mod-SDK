"""The optional first-person cockpit: its model and materials under Art/Cockpit and the CockpitData asset that
describes it. Pack bakes that asset into the cooked cockpit prefab.

The spec's "cockpit": {"kind": "il2" (default) | "generic", "export": <folder>, "eye": [x, y, z], "worldNear": m,
"aimEye": [x, y, z], "aimWorldNear": m, "upEye": [x, y, z],
"hide": [airframe node], "initialVisibility": {cockpit node: bool},
"needles": [..], "switches": [..], "controls": [..], "materialOffsets": [..],
"guns": {"CANNON01": weapon entry}, "night": {"dawn", "dusk"}}. guns ties an IL-2 gun hook to a weapon entry where no
entry has that hook as its one fire point. A generic
export holds cockpit.json (our description, cockpit_description.py) beside its model and textures; an IL-2 export is
converted to the same description, with the eye on the sight axis (il2_cockpit_description._eye); "eye" replaces it.
A control names the part whose tag the cockpit control mode shows (control, node, labelOffset, optional node-local point).

The bomb aimer's position is the same kind of cockpit under the spec's "bombAimer" (same keys), staged under
Art/BombAimer and written to FlightData.bombAimerCockpitData. Its eye is the bombardier's head (CAMERA) and its aimEye
the sight's eyepiece (CAMERAAIM), which the bombsight view looks through; a bomb aimer without a sight eye is refused.

Each gunner position is one more under the spec's "gunners": [{"name": "TGunner", "turret": <index into
flightTurretDatas>, "export": <folder>, ...same keys}], staged under Art/Gunners/<name> and written to
FlightData.gunnerCockpits with its turret. Its eye rides the node its CAMERA hook sits on (eyeNode), looking along
that hook (eyeForward / eyeUp): the gunner's view goes with the gun. The airframe's own gun of the position and the
gunner's figure are hidden from inside (il2_cockpit_description.gunner_hidden); "hide" replaces that list."""
import functools
import hashlib
import json
import os
import posixpath

from . import cockpit_description, il2_cockpit_description, import_plan, templates
from .fields import Array, flatten
from .cockpit_description import TEXTURE_AXES
from .spec import SpecError
from .stage import gltf_nodes

ASSET = "ShanghaiWindy.Core.CockpitData"
KINDS = ("il2", "generic")
# Description key, material slot, importer settings. Both maps are optional per material.
MAPS = (("normal", "_BumpMap", "NormalMap"), ("mask", "_MaskMap", "Default"))
# The material template that carries each surface; the runtime sets the render state from the surface.
TEMPLATES = {"Hidden": "Blend", "Mask": "Blend", "Reticle": "Additive"}


ROLE_PILOT = "pilot"
ROLE_BOMB_AIMER = "bombAimer"
ROLE_GUNNER = "gunner"
GUNNERS = "gunners"


class Position:
    """A crew position with a cockpit of its own: its spec key, its file stem's suffix, its art folder, the FlightData
    field it is written to and its role. A gunner's position is one entry of the spec's gunners list (index)."""

    def __init__(self, key, suffix, art, field, role, index=None):
        self.key = key
        self.suffix = suffix
        self.art = art
        self.field = field
        self.role = role
        self.index = index
        # The position looks through a bombsight: its aimEye is the sight's eyepiece and it must have one.
        self.has_sight = role == ROLE_BOMB_AIMER

    def settings(self, spec):
        if self.index is None:
            return spec.data.get(self.key)
        return (spec.data.get(GUNNERS) or [])[self.index]


PILOT = Position("cockpit", "Cockpit", "Art/Cockpit", "cockpitData", ROLE_PILOT)
BOMB_AIMER = Position("bombAimer", "BombAimer", "Art/BombAimer", "bombAimerCockpitData", ROLE_BOMB_AIMER)
POSITIONS = (PILOT, BOMB_AIMER)


def gunner(index, entry):
    name = entry.get("name") or ""
    return Position(f"{GUNNERS}[{index}]", f"Gunner_{name}", f"Art/Gunners/{name}", "gunnerCockpits", ROLE_GUNNER, index)


def gunners(spec):
    """The spec's gunner positions, in its order."""
    return [gunner(i, entry) for i, entry in enumerate(spec.data.get(GUNNERS) or [])]


def positions(spec):
    """Every position the spec declares a cockpit for."""
    return [p for p in POSITIONS + tuple(gunners(spec)) if declared(spec, p)]


def declared(spec, position=PILOT):
    return bool((position.settings(spec) or {}).get("export"))


def stem(spec, position=PILOT):
    return f"{spec.model_stem}_{position.suffix}"


def folder(spec, position=PILOT):
    return f"{spec.folder}/{position.art}"


def asset_path(spec, position=PILOT):
    """Relative to the aircraft folder, for the FlightData field."""
    return f"{position.art}/{stem(spec, position)}.asset"


def describe(spec, position=PILOT):
    """(export folder, the checked description with the spec's entries applied)."""
    key = position.key
    settings = position.settings(spec)
    kind = settings.get("kind", "il2")
    if kind not in KINDS:
        raise SpecError(f"{key}.kind is one of {', '.join(KINDS)}, got {kind!r}")
    directory = spec.resolve(settings["export"])
    if not os.path.isdir(directory):
        raise SpecError(f"{key}.export: no folder at {directory}")
    nodes = None
    if kind == "il2":
        data, nodes = il2_cockpit_description.convert(directory, spec.data.get("weapons"), settings.get("guns"),
                                                      position.role, airframe_nodes(spec), settings.get("turret"))
    else:
        path = os.path.join(directory, "cockpit.json")
        if not os.path.isfile(path):
            raise SpecError(f"{key}.export: no cockpit.json in {directory}")
        with open(path, encoding="utf-8-sig") as f:
            data = json.load(f)
    description = cockpit_description.parse(data, f"{key} description")
    description = cockpit_description.override(description, settings, nodes)
    if position.has_sight and description["aimEye"] is None:
        raise SpecError(f"{key}: no sight eye; the export has no CAMERAAIM hook, so give {key}.aimEye")
    if position.role == ROLE_GUNNER and not description.get("eyeNode"):
        raise SpecError(f"{key}: the eye rides no node, so it cannot follow the gun; give {key}.eyeNode")
    return directory, description


def airframe_nodes(spec):
    """Node names of the IL-2 airframe export, or None for another source or a missing export."""
    if not spec.is_il2:
        return None
    glb = os.path.join(spec.resolve(spec.source["export"]), spec.source["type"] + ".glb")
    if not os.path.isfile(glb):
        return None
    return {n["name"] for n in gltf_nodes(glb)}


SHARED_TEXTURES = "Art/SharedTextures"


def stage(spec, plan):
    """Adds every declared position's cockpit files to the stage plan. Positions cut from one IL-2 cockpit whose
    exports carry the same texture files (same names, same bytes) share one staged folder, so the mod build ships the
    set once (SharedDependencyPlanner) instead of a copy per position."""
    described = []
    for position in positions(spec):
        try:
            described.append((position, *describe(spec, position)))
        except (SpecError, OSError, ValueError) as e:
            plan.problems.append(str(e))
    owners = {}
    for position, directory, description in described:
        owners.setdefault(_texture_digest(os.path.join(directory, description["textures"])), []).append(position)
    for position, directory, description in described:
        group = owners[_texture_digest(os.path.join(directory, description["textures"]))]
        textures = f"{SHARED_TEXTURES}/{group[0].suffix}" if len(group) > 1 else f"{position.art}/Textures"
        _stage(spec, plan, position, directory, description, textures)


def _texture_digest(folder):
    digest = hashlib.sha256()
    if os.path.isdir(folder):
        for name in sorted(os.listdir(folder)):
            full = os.path.join(folder, name)
            if os.path.isfile(full):
                digest.update(name.encode("utf-8") + b"\0")
                with open(full, "rb") as f:
                    digest.update(hashlib.sha256(f.read()).digest())
    return digest.hexdigest()


def map_path(art, path):
    """A material row's map path, relative to the position's art folder, as an asset path of the aircraft."""
    return posixpath.normpath(f"{art}/{path}")


def _stage(spec, plan, position, directory, description, textures):
    art = position.art
    model = os.path.join(directory, description["model"])
    plan.copy(model, f"{art}/{stem(spec, position)}.fbx")
    plan.copy_folder(os.path.join(directory, description["textures"]), textures)
    # Rows point at the staged folder relative to the art folder: Textures/, or the shared folder.
    target = posixpath.relpath(textures, art)
    prefix = description["textures"].rstrip("/") + "/"
    for row in description["materials"]:
        for key in ("texture",) + tuple(m[0] for m in MAPS):
            if row.get(key):
                name = row[key][len(prefix):] if row[key].startswith(prefix) else row[key]
                row[key] = f"{target}/{name}"
    description.update(model=f"{stem(spec, position)}.fbx", textures=target)
    text = (json.dumps(description, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    plan.files.append((f"{art}/{stem(spec, position)}.model.json", f"{directory} and the spec", lambda: text))


def load_info(spec, project, position=PILOT):
    path = project.file(f"{folder(spec, position)}/{stem(spec, position)}.model.json")
    if not os.path.isfile(path):
        raise SpecError(f"{path} missing: run stage first")
    with open(path, encoding="utf-8-sig") as f:
        return cockpit_description.parse(json.load(f), path)


def _surface(art, row):
    slots = [("texture", "_BaseMap")] + [(key, slot) for key, slot, _ in MAPS]
    surface = TEMPLATES.get(row["surface"], row["surface"])
    properties = {"template": templates.active().cockpit_material(surface),
                  "textures": {slot: {"$asset": map_path(art, row[key])} if row.get(key) else None
                               for key, slot in slots},
                  "colors": {"_BaseColor": row["color"]}}
    runtime = {"surface": cockpit_description.SURFACES.index(row["surface"]), "cutoff": row["cutoff"],
               "depthWrite": row["depthWrite"], "glow": row["glow"], "isNight": row["night"]}
    return properties, runtime


def material_table(rows, scrolled=(), position=PILOT):
    """Materials whose texture scrolls (materialOffsets) keep an asset of their own."""
    return import_plan.MaterialTable(rows, f"{position.art}/Materials", functools.partial(_surface, position.art),
                                     separate=scrolled)


def _scrolled(info):
    return {m["material"] for m in info.get("materialOffsets") or []}


def import_ops(spec, project, position=PILOT):
    info = load_info(spec, project, position)
    rows, base = info["materials"], position.art
    settings = {}
    for row in rows:
        if row.get("texture"):
            entry = settings.setdefault(row["texture"], {"alphaIsTransparency": False})
            entry["alphaIsTransparency"] |= row["surface"] != "Opaque"
            entry.update(import_plan._wrap_settings(row))
    for row in rows:
        for key, _, kind in MAPS:
            if row.get(key):
                settings[row[key]] = {**import_plan.data_texture_settings(kind),
                                      **import_plan._wrap_settings(row)}
    ops = []
    for texture, values in settings.items():
        path = map_path(base, texture)
        if not os.path.isfile(project.file(f"{spec.folder}/{path}")):
            raise SpecError(f"{spec.folder}/{path} missing: run stage first")
        ops.append({"op": "importer", "path": path, "set": values})
    table = material_table(rows, _scrolled(info), position)
    ops.extend(table.writes)
    ops.append({"op": "importer", "path": f"{base}/{stem(spec, position)}.fbx",
                "set": {"globalScale": 1.0, "useFileScale": True, "importVisibility": True, "importCameras": False,
                        "importLights": False, "importBlendShapes": False, "isReadable": True, "addCollider": False,
                        "meshCompression": "Off", "animationType": "None", "importAnimation": False,
                        "materialImportMode": "ImportStandard"},
                "replaceMaterialRemaps": True,
                "remap": table.remap})
    return ops, [f"{position.key} materials: {len(rows)} slots, {len(table.writes)} assets"]


def _input(source, models):
    """An input as CockpitInput: a pressure model's name becomes its index in the cockpit's list."""
    fields = {k: v for k, v in source.items() if k != "model"}
    if "model" in source:
        fields["index"] = models.index(source["model"])
    fields["curve"] = Array(source.get("curve", []))
    if "divisor" in source:
        fields["divisor"] = dict(source["divisor"], curve=Array(source["divisor"]["curve"]))
    if "second" in source:
        fields["second"] = dict(source["second"], curves=Array(
            {"at": row["at"], "curve": Array(row["curve"])} for row in source["second"]["curves"]))
    return fields


def _clauses(clauses):
    """CockpitClause[]: the description's "or" is startsGroup."""
    return Array({"channel": c["channel"], "index": c["index"], "min": c["min"], "max": c["max"],
                  "startsGroup": c["or"]} for c in clauses or [])


def _turn(turn, models):
    return {"axis": turn["axis"], "offset": turn["offset"],
            "inputs": Array(_input(i, models) for i in turn["inputs"]), "gate": _clauses(turn.get("gate"))}


def _switch(entry):
    return dict(entry, conditions=_clauses(entry.get("conditions")))


def build_ops(spec, project, report, position=PILOT):
    """The CockpitData asset. Its validation (nodes, channels, materials) runs in the editor: Validate and Pack."""
    info = load_info(spec, project, position)
    base = position.art
    table = material_table(info["materials"], _scrolled(info), position)
    models = [m["name"] for m in info["pressureModels"]]
    fields = flatten({
        "model": {"$asset": f"{base}/{stem(spec, position)}.fbx"},
        "hiddenNodes": Array(info["hiddenNodes"]), "hideAirframeNodes": Array(info["hideAirframe"]),
        "eyePosition": info["eye"], "worldNearClip": info["worldNear"],
        "hasAimEye": info["aimEye"] is not None, "aimEyePosition": info["aimEye"] or [0.0, 0.0, 0.0],
        "hasUpEye": info.get("upEye") is not None, "upEyePosition": info.get("upEye") or [0.0, 0.0, 0.0],
        "aimWorldNearClip": info["aimWorldNear"], "hasGyroSight": info["gyroSight"], "lookAzimuth": info["look"]["azimuth"], "lookUp": info["look"]["up"],
        "lookDown": info["look"]["down"], "dawnHour": info["night"]["dawn"], "duskHour": info["night"]["dusk"],
        "materials": Array({"material": reference, **runtime} for reference, runtime in table.bindings),
        "needles": Array({"node": n["node"], "turns": Array(_turn(t, models) for t in n["turns"]),
                          "slides": Array(_turn(t, models) for t in n.get("slides", []))} for n in info["needles"]),
        "switches": Array(_switch(s) for s in info["switches"]),
        "controls": Array({"control": c["control"], "engine": c.get("engine", 0), "node": c["node"],
                           "labelOffset": c["labelOffset"],
                           "hasPoint": "point" in c, "point": c.get("point", [0.0, 0.0, 0.0])}
                          for c in info["controls"]),
        "pressureModels": Array(dict(m, temperatureCurve=Array(m["temperatureCurve"]), rpmCurve=Array(m["rpmCurve"]))
                                for m in info["pressureModels"]),
        "pumpInvertedDrainRpmPerFrame": info["pumpInvertedDrainRpmPerFrame"],
        # Written only for a riding eye: an SDK from before these fields would refuse them.
        **({"eyeNode": info["eyeNode"], "eyeForward": info["eyeForward"], "eyeUp": info["eyeUp"]}
           if info.get("eyeNode") else {}),
        # Written only for a telescope sight, for the same reason.
        **({"hasTelescope": True, "telescopeEyePosition": info["telescope"]["eye"],
            "telescopeFieldOfView": info["telescope"]["fov"]} if info.get("telescope") else {}),
        "materialOffsets": Array({"material": table.remap[m["material"]], "axis": TEXTURE_AXES.index(m["axis"]),
                                  "scale": m["scale"], "inputs": Array(_input(i, models) for i in m["inputs"])}
                                 for m in info["materialOffsets"]),
    })
    skipped = info["skipped"]
    report.append(f"{position.key}: {len(table.writes)} materials, eye {info['eye']}, "
                  f"{len(info['needles'])} moving part(s), {len(info['switches'])} switched, "
                  f"{len(info['controls'])} control tag(s), {len(info['materialOffsets'])} texture scroll(s)"
                  + (f", not driven: {', '.join(sorted(skipped))}" if skipped else ""))
    return [{"op": "asset.write", "path": asset_path(spec, position), "type": ASSET, "fields": fields}]

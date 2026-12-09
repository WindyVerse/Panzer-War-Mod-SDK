"""The optional first-person cockpit: its model and materials under Art/Cockpit and the CockpitData asset that
describes it. Pack bakes that asset into the cooked cockpit prefab.

The spec's "cockpit": {"kind": "il2" (default) | "generic", "export": <folder>, "eye": [x, y, z], "worldNear": m,
"hide": [airframe node], "needles": [..], "switches": [..], "controls": [..], "night": {"dawn", "dusk"}}. A generic
export holds cockpit.json (our description, cockpit_description.py) beside its model and textures; an IL-2 export is
converted to the same description, with the eye on the sight axis (il2_cockpit_description._eye); "eye" replaces it.
A control names the part whose tag the cockpit control mode shows (control, node, labelOffset, optional node-local point)."""
import json
import os

from . import cockpit_description, il2_cockpit_description, import_plan, templates
from .fields import Array, flatten
from .spec import SpecError

ASSET = "ShanghaiWindy.Core.CockpitData"
KINDS = ("il2", "generic")
# Description key, material slot, importer settings. Both maps are optional per material.
MAPS = (("normal", "_BumpMap", "NormalMap"), ("mask", "_MaskMap", "Default"))
# The material template that carries each surface; the runtime sets the render state from the surface.
TEMPLATES = {"Hidden": "Blend", "Mask": "Blend", "Reticle": "Additive"}


def declared(spec):
    return bool((spec.data.get("cockpit") or {}).get("export"))


def stem(spec):
    return f"{spec.model_stem}_Cockpit"


def folder(spec):
    return f"{spec.folder}/Art/Cockpit"


def asset_path(spec):
    """Relative to the aircraft folder, for the FlightData field."""
    return f"Art/Cockpit/{stem(spec)}.asset"


def describe(spec):
    """(export folder, the checked description with the spec's entries applied)."""
    settings = spec.data["cockpit"]
    kind = settings.get("kind", "il2")
    if kind not in KINDS:
        raise SpecError(f"cockpit.kind is one of {', '.join(KINDS)}, got {kind!r}")
    directory = spec.resolve(settings["export"])
    if not os.path.isdir(directory):
        raise SpecError(f"cockpit.export: no folder at {directory}")
    nodes = None
    if kind == "il2":
        data, nodes = il2_cockpit_description.convert(directory)
    else:
        path = os.path.join(directory, "cockpit.json")
        if not os.path.isfile(path):
            raise SpecError(f"cockpit.export: no cockpit.json in {directory}")
        with open(path, encoding="utf-8-sig") as f:
            data = json.load(f)
    description = cockpit_description.parse(data, "cockpit description")
    return directory, cockpit_description.override(description, settings, nodes)


def stage(spec, plan):
    """Adds the cockpit files to the stage plan."""
    if not declared(spec):
        return
    try:
        directory, description = describe(spec)
    except (SpecError, OSError, ValueError) as e:
        plan.problems.append(str(e))
        return
    model = os.path.join(directory, description["model"])
    plan.copy(model, f"Art/Cockpit/{stem(spec)}.fbx")
    plan.copy_folder(os.path.join(directory, description["textures"]), "Art/Cockpit/Textures")
    # In the aircraft folder the textures always sit in Textures/.
    prefix = description["textures"].rstrip("/") + "/"
    for row in description["materials"]:
        for key in ("texture",) + tuple(m[0] for m in MAPS):
            if row.get(key):
                name = row[key][len(prefix):] if row[key].startswith(prefix) else row[key]
                row[key] = f"Textures/{name}"
    description.update(model=f"{stem(spec)}.fbx", textures="Textures")
    text = (json.dumps(description, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    plan.files.append((f"Art/Cockpit/{stem(spec)}.model.json", f"{directory} and the spec", lambda: text))


def load_info(spec, project):
    path = project.file(f"{folder(spec)}/{stem(spec)}.model.json")
    if not os.path.isfile(path):
        raise SpecError(f"{path} missing: run stage first")
    with open(path, encoding="utf-8-sig") as f:
        return cockpit_description.parse(json.load(f), path)


def _surface(row):
    slots = [("texture", "_BaseMap")] + [(key, slot) for key, slot, _ in MAPS]
    surface = TEMPLATES.get(row["surface"], row["surface"])
    properties = {"template": templates.active().cockpit_material(surface),
                  "textures": {slot: {"$asset": f"Art/Cockpit/{row[key]}"} if row.get(key) else None
                               for key, slot in slots},
                  "colors": {"_BaseColor": row["color"]}}
    runtime = {"surface": cockpit_description.SURFACES.index(row["surface"]), "cutoff": row["cutoff"],
               "depthWrite": row["depthWrite"], "glow": row["glow"], "isNight": row["night"]}
    return properties, runtime


def material_table(rows):
    return import_plan.MaterialTable(rows, "Art/Cockpit/Materials", _surface)


def import_ops(spec, project):
    info = load_info(spec, project)
    rows, base = info["materials"], "Art/Cockpit"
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
        path = f"{base}/{texture}"
        if not os.path.isfile(project.file(f"{spec.folder}/{path}")):
            raise SpecError(f"{spec.folder}/{path} missing: run stage first")
        ops.append({"op": "importer", "path": path, "set": values})
    table = material_table(rows)
    ops.extend(table.writes)
    ops.append({"op": "importer", "path": f"{base}/{stem(spec)}.fbx",
                "set": {"globalScale": 1.0, "useFileScale": True, "importVisibility": True, "importCameras": False,
                        "importLights": False, "importBlendShapes": False, "isReadable": True, "addCollider": False,
                        "meshCompression": "Off", "animationType": "None", "importAnimation": False,
                        "materialImportMode": "ImportStandard"},
                "replaceMaterialRemaps": True,
                "remap": table.remap})
    return ops, [f"cockpit materials: {len(rows)} slots, {len(table.writes)} assets"]


def _input(source, models):
    """An input as CockpitInput: a pressure model's name becomes its index in the cockpit's list."""
    fields = {k: v for k, v in source.items() if k != "model"}
    if "model" in source:
        fields["index"] = models.index(source["model"])
    fields["curve"] = Array(source["curve"])
    return fields


def _turn(turn, models):
    return {"axis": turn["axis"], "offset": turn["offset"],
            "inputs": Array(_input(i, models) for i in turn["inputs"])}


def build_ops(spec, project, report):
    """The CockpitData asset. Its validation (nodes, channels, materials) runs in the editor: Validate and Pack."""
    info = load_info(spec, project)
    base = "Art/Cockpit"
    table = material_table(info["materials"])
    models = [m["name"] for m in info["pressureModels"]]
    fields = flatten({
        "model": {"$asset": f"{base}/{stem(spec)}.fbx"},
        "hiddenNodes": Array(info["hiddenNodes"]), "hideAirframeNodes": Array(info["hideAirframe"]),
        "eyePosition": info["eye"], "worldNearClip": info["worldNear"], "lookAzimuth": info["look"]["azimuth"], "lookUp": info["look"]["up"],
        "lookDown": info["look"]["down"], "dawnHour": info["night"]["dawn"], "duskHour": info["night"]["dusk"],
        "materials": Array({"material": reference, **runtime} for reference, runtime in table.bindings),
        "needles": Array({"node": n["node"], "turns": Array(_turn(t, models) for t in n["turns"]),
                          "slides": Array(_turn(t, models) for t in n.get("slides", []))} for n in info["needles"]),
        "switches": Array(info["switches"]),
        "controls": Array({"control": c["control"], "engine": c.get("engine", 0), "node": c["node"],
                           "labelOffset": c["labelOffset"],
                           "hasPoint": "point" in c, "point": c.get("point", [0.0, 0.0, 0.0])}
                          for c in info["controls"]),
        "pressureModels": Array(dict(m, temperatureCurve=Array(m["temperatureCurve"]), rpmCurve=Array(m["rpmCurve"]))
                                for m in info["pressureModels"]),
    })
    skipped = info["skipped"]
    report.append(f"cockpit: {len(table.writes)} materials, eye {info['eye']}, "
                  f"{len(info['needles'])} moving part(s), {len(info['switches'])} switched, "
                  f"{len(info['controls'])} control tag(s)"
                  + (f", not driven: {', '.join(sorted(skipped))}" if skipped else ""))
    return [{"op": "asset.write", "path": asset_path(spec), "type": ASSET, "fields": fields}]

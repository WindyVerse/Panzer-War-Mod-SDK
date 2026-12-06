"""An IL-2 cockpit export -> our cockpit description. Everything IL-2 about a cockpit is here and in
il2_instruments.py: the export's files, its material states, its sight materials and its night layers.

The export folder holds <type>.fbx, materials.json, Textures/, <type>.cockpit.json (eye, look limits, night
materials, instrument code) and <type>.glb (node tree and hidden chunks)."""
import json
import os

from . import il2_instruments
from .spec import SpecError
from .stage import gltf_nodes

# The smallest alpha a blended surface still draws.
BLEND_CLIP = 0.004
# The class.lookLimits fields of the sidecar (il2_cockpit_class.py reads them up the class chain).
LOOK_LIMITS = ("minMaxAzimut", "maxTangage", "minTangage")


def _load(path):
    with open(path, encoding="utf-8-sig") as f:
        return json.load(f)


def _surface(row, reticle):
    """(surface, alpha clip, writes depth) from the source material state."""
    # IL-2's sight: the mask marks the glass, the reticle shows inside it.
    if row["name"] == "Mask":
        # Its colour is fully transparent: nothing may be clipped.
        return "Mask", 0.0, False
    if not row.get("texture"):
        return "Hidden", 0.0, False
    if row["name"] == reticle:
        return "Reticle", BLEND_CLIP, False
    state = row.get("il2") or {}
    clip = state.get("AlphaTestVal", row.get("alphaCutoff") or 0.5)
    if state.get("tfBlendAdd"):
        return "Additive", BLEND_CLIP, False
    mode = row.get("alphaMode")
    if mode == "BLEND":
        return "Blend", clip if state.get("tfTestA") else BLEND_CLIP, not state.get("tfNoWriteZ")
    if mode == "MASK":
        return "Cutout", clip, True
    return "Opaque", 0.0, True


def _material(row, reticle, night):
    kind, clip, depth = _surface(row, reticle)
    entry = {"name": row["name"], "surface": kind, "cutoff": clip, "depthWrite": depth,
             "color": row.get("baseColorFactor") or [1, 1, 1, 1], "night": row["name"] in night,
             # Night layers are lamps and the reticle is light: both shine with their own colour.
             "glow": 1.0 if row["name"] in night or kind == "Reticle" else 0.0}
    for key in ("texture", "normal", "mask", "wrap"):
        if row.get(key):
            entry[key] = row[key]
    return entry


def convert(directory):
    """(description as plain data, node names of the model)."""
    names = [n for n in os.listdir(directory) if n.endswith(".cockpit.json")]
    if len(names) != 1:
        raise SpecError(f"cockpit.export: {directory} needs exactly one <type>.cockpit.json")
    kind = names[0][:-len(".cockpit.json")]
    sidecar = _load(os.path.join(directory, names[0]))
    rows = _load(os.path.join(directory, "materials.json"))
    nodes = gltf_nodes(os.path.join(directory, kind + ".glb"))

    camera = ((sidecar.get("hooks") or {}).get("camera") or {}).get("CAMERA") or {}
    if not camera.get("unity"):
        raise SpecError("the cockpit sidecar has no hooks.camera.CAMERA")
    source = sidecar.get("class") or {}
    limits = source.get("lookLimits") or {}
    missing = [key for key in LOOK_LIMITS if key not in limits]
    if missing:
        raise SpecError(f"the cockpit sidecar's class.lookLimits lacks {', '.join(missing)}; re-export the cockpit")
    night = (sidecar.get("materials") or {}).get("night") or []
    description = {
        "model": f"{kind}.fbx", "textures": "Textures", "eye": camera["unity"],
        "look": {"azimuth": limits["minMaxAzimut"], "up": limits["maxTangage"], "down": -limits["minTangage"]},
        "hiddenNodes": [n["name"] for n in nodes if n["hidden"]],
        "materials": [_material(row, source.get("reticleMaterial"), night) for row in rows],
    }

    # The class code and the model disagree on case here and there (IL-2 chunk names ignore it), and the code names
    # parts a variant's model may not have.
    known = {n["name"].lower(): n for n in nodes}
    turns, skipped = il2_instruments.bindings(sidecar)
    switched, unswitched = il2_instruments.switches(sidecar)
    skipped.update(unswitched)
    description["needles"], description["switches"] = [], []
    for name, value in turns.items():
        if name.lower() in known:
            description["needles"].append({"node": known[name.lower()]["name"], "turns": value})
        else:
            skipped[name] = "not in the model"
    for name, value in switched.items():
        node = known.get(name.lower())
        if node is None or not node["mesh"]:
            skipped[name] = "nothing to draw"
        else:
            description["switches"].append(dict(value, node=node["name"]))
    description["skipped"] = skipped
    return description, [n["name"] for n in nodes]

"""An IL-2 cockpit export -> our cockpit description. Everything IL-2 about a cockpit is here and in
il2_instruments.py: the export's files, its material states, its sight materials and its night layers.

The export folder holds <type>.fbx, materials.json, Textures/, <type>.cockpit.json (eye, look limits, night
materials, instrument code) and <type>.glb (node tree and hidden chunks)."""
import json
import os

from . import il2_instruments
from .cockpit_description import WORLD_NEAR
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
    # IL-2's sight: the mask is a depth-only plate with an aperture at the sight glass; the reticle shows through it.
    if row["name"] == "Mask":
        # Its colour is fully transparent: nothing may be clipped. Its depth is the aperture.
        return "Mask", 0.0, not (row.get("il2") or {}).get("tfNoWriteZ")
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


def _eye(hooks, rows):
    """The head at IL-2's normal view depth (CAMERA), moved onto the sight axis (CAMERAAIM's side and height).
    Our cockpit view is also the aiming view, and the sight mask's aperture only frames the reticle from that axis:
    off it, part of the reticle is cut away (the Bf 109's CAMERA sits 19 mm left of its Revi). A cockpit without a
    sight mask keeps CAMERA: the He 111's pilot has no sight, yet its CAMERAAIM sits 57 mm aside."""
    camera = (hooks.get("CAMERA") or {}).get("unity")
    if not camera:
        raise SpecError("the cockpit sidecar has no hooks.camera.CAMERA")
    aim = (hooks.get("CAMERAAIM") or {}).get("unity")
    if not aim or not any(row["name"] == "Mask" for row in rows):
        return camera
    return [aim[0], aim[1], camera[2]]


def convert(directory):
    """(description as plain data, node names of the model)."""
    names = [n for n in os.listdir(directory) if n.endswith(".cockpit.json")]
    if len(names) != 1:
        raise SpecError(f"cockpit.export: {directory} needs exactly one <type>.cockpit.json")
    kind = names[0][:-len(".cockpit.json")]
    sidecar = _load(os.path.join(directory, names[0]))
    rows = _load(os.path.join(directory, "materials.json"))
    nodes = gltf_nodes(os.path.join(directory, kind + ".glb"))

    eye = _eye((sidecar.get("hooks") or {}).get("camera") or {}, rows)
    source = sidecar.get("class") or {}
    limits = source.get("lookLimits") or {}
    missing = [key for key in LOOK_LIMITS if key not in limits]
    if missing:
        raise SpecError(f"the cockpit sidecar's class.lookLimits lacks {', '.join(missing)}; re-export the cockpit")
    night = (sidecar.get("materials") or {}).get("night") or []
    description = {
        "model": f"{kind}.fbx", "textures": "Textures", "eye": eye, "worldNear": WORLD_NEAR,
        "look": {"azimuth": limits["minMaxAzimut"], "up": limits["maxTangage"], "down": -limits["minTangage"]},
        "hiddenNodes": [n["name"] for n in nodes if n["hidden"]],
        "materials": [_material(row, source.get("reticleMaterial"), night) for row in rows],
    }

    # The class code and the model disagree on case here and there (IL-2 chunk names ignore it), and the code names
    # parts a variant's model may not have.
    known = {n["name"].lower(): n for n in nodes}
    moving, skipped = il2_instruments.bindings(sidecar)
    switched, unswitched = il2_instruments.switches(sidecar)
    skipped.update(unswitched)
    description["needles"], description["switches"] = [], []
    for name, value in moving.items():
        if name.lower() in known:
            description["needles"].append(dict(value, node=known[name.lower()]["name"]))
        else:
            skipped[name] = "not in the model"
    description["pressureModels"] = il2_instruments.pressure_models(description["needles"])
    for name, value in switched.items():
        node = known.get(name.lower())
        if node is None or not node["mesh"]:
            skipped[name] = "nothing to draw"
        else:
            description["switches"].append(dict(value, node=node["name"]))
    description["skipped"] = skipped
    return description, [n["name"] for n in nodes]

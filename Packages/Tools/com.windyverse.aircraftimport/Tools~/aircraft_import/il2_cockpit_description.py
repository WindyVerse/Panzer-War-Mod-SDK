"""An IL-2 cockpit export -> our cockpit description. Everything IL-2 about a cockpit is here and in
il2_instruments.py: the export's files, its material states, its sight materials and its night layers.

The export folder holds <type>.fbx, materials.json, Textures/, <type>.cockpit.json (eye, look limits, night
materials, instrument code) and <type>.glb (node tree and hidden chunks)."""
import json
import math
import os

from . import il2_instruments, mathx
from .cockpit_description import EVER, MIN_WORLD_NEAR, WORLD_NEAR
from .spec import SpecError
from .stage import gltf_nodes

# The smallest alpha a blended surface still draws.
BLEND_CLIP = 0.004
# The class.lookLimits fields of the sidecar (il2_cockpit_class.py reads them up the class chain).
LOOK_LIMITS = ("minMaxAzimut", "maxTangage", "minTangage")
# CockpitChannels.GunsightView: 1 while the head is on the gunsight.
GUNSIGHT_VIEW = "GunsightView"
# A bomb aimer's eyepiece (CAMERAAIM) looks straight down in the model, which the bombsight view relies on
# (FlightBombsightCameraMode turns the model's stage with the view from that rest direction); the most its y may differ.
SIGHT_DOWN = [0.0, -1.0, 0.0]
SIGHT_DOWN_TOLERANCE = 0.0002
# Where the gunsight controls' tags sit when the spec names no part: the fixed reticle for the dimmer, the K-14's gyro
# reticle for the range, its mode and wingspan knobs (panel units from the part, x right, y down).
SIGHT_ANCHORS = (("SightBrightness", il2_instruments.GYRO_FIXED_RETICLE, [90, 70]),)
GYRO_ANCHORS = (("SightRange", il2_instruments.GYRO_RETICLE, [-90, 70]), ("SightMode", "Z_Mode1", [0, -40]),
                ("SightSpan", "Z_Target1", [0, -40]))


def _load(path):
    with open(path, encoding="utf-8-sig") as f:
        return json.load(f)


def _is_aperture(row):
    """IL-2's sight mask (the Z_Z_MASK chunk): a blended material of no colour at all that writes depth, a plate with an
    aperture at the sight glass that the reticle shows through. Classes name it Mask, mask or ReticleMask; the
    telescope sights' textured Mask (SBD-3, D3A1) is a visible plate of their aiming view, not an aperture."""
    color = row.get("baseColorFactor") or [1, 1, 1, 1]
    return (row.get("alphaMode") == "BLEND" and len(color) == 4 and color[3] == 0
            and not (row.get("il2") or {}).get("tfNoWriteZ"))


def _surface(row, reticles):
    """(surface, alpha clip, writes depth) from the source material state."""
    if _is_aperture(row):
        # Its colour is fully transparent: nothing may be clipped. Its depth is the aperture.
        return "Mask", 0.0, True
    if not row.get("texture"):
        return "Hidden", 0.0, False
    if row["name"] in reticles:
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


def _material(row, reticles, night):
    kind, clip, depth = _surface(row, reticles)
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
    if not aim or not any(_is_aperture(row) for row in rows):
        return camera
    return [aim[0], aim[1], camera[2]]


# The crew member a gunner position replaces (astatePilotIndx + 1) is not drawn from inside: the chunks IL-2's
# Aircraft.doRemoveBodyFromPlane names for that member, with our airframe's _D0 / _D1 states.
CREW_CHUNKS = ("Pilot{n}_D0", "Pilot{n}_D1", "Head{n}_D0", "HMask{n}_D0", "Pilot{n}_FAK", "Head{n}_FAK",
               "Pilot{n}_FAL", "Head{n}_FAL")
# Roles of cockpit.Position.
ROLES = ("pilot", "bombAimer", "gunner")


def gunner_hidden(gunner, airframe=None):
    """Airframe nodes a gunner position hides: the class's doFocusEnter chunks (the position's own gun) and its crew
    member. airframe: the airframe model's node names, when known; names it lacks are left out."""
    names = list(gunner.get("focusHide") or [])
    index = gunner.get("pilotIndex")
    if index is not None:
        names += [pattern.format(n=index + 1) for pattern in CREW_CHUNKS]
    out = []
    for name in names:
        if (airframe is None or name in airframe) and name not in out:
            out.append(name)
    return out


# CockpitGunner.moveGun(Orient orient): the position's own gun.
OWN_GUN = (("orient.getYaw()", "gunner_yaw_e%d"), ("orient.getTangage()", "gunner_pitch_e%d"))


def own_gun(sidecar, turret):
    """The sidecar with its moveGun readings bound to the turret the position mans."""
    text = json.dumps(sidecar)
    for java, name in OWN_GUN:
        text = text.replace(java, name % turret)
    return json.loads(text)


def _gunner_eye(hooks, known):
    """(eye, node it rides, forward, up): IL-2's gunner camera is its CAMERA hook, on the chunk the gun turns."""
    camera = hooks.get("CAMERA")
    if not camera:
        raise SpecError("the gunner sidecar has no hooks.camera.CAMERA")
    if camera.get("unityUp") is None:
        raise SpecError("the gunner sidecar's CAMERA has no unityUp; re-export it with il2_cockpit.py --role gunner")
    node = known.get((camera.get("chunk") or "").lower())
    if node is None:
        raise SpecError(f"the gunner's CAMERA hook sits on {camera.get('chunk')!r}, which is not in the model")
    return list(camera["unity"]), node["name"], list(camera["unityForward"]), list(camera["unityUp"])


def _rest_view(description, nodes):
    """Include the eye's fixed animation turns in the rest view. The eye point stays in the bind pose:
    the cooked eye rides its node and already follows those turns at runtime."""
    fixed = {n["node"].lower(): [turn for turn in n["turns"] if turn["offset"] and not turn["inputs"]
                                 and not turn.get("gate")] for n in description["needles"]}
    if not any(fixed.values()):
        return
    by_name = {n["name"].lower(): n for n in nodes}
    path = []
    name = description["eyeNode"].lower()
    while name in by_name:
        if name in path:
            raise SpecError(f"cycle in the cockpit CAMERA hierarchy at {name}")
        path.append(name)
        name = (by_name[name].get("parent") or "").lower()

    # Apply child turns first. Each axis is still in the bind frame, and the evaluator multiplies turns in
    # declaration order, so the last turn of one binding acts first on the camera vectors.
    for i, name in enumerate(path):
        for turn in reversed(fixed.get(name, [])):
            # Undo the local axis mapping in il2_instruments.AXES. Rotation axes change sign on reflection.
            x, y, z = turn["axis"]
            axis = [y, x, -z]
            for ancestor in path[i:]:
                attach = by_name[ancestor].get("hierarchyAttach")
                if attach is not None:
                    axis = [mathx.dot(row, axis) for row in attach[:3]]
            length = math.sqrt(mathx.dot(axis, axis))
            if not math.isfinite(length) or length < 1e-6:
                raise SpecError(f"invalid cockpit CAMERA rotation axis at {name}")
            x, y, z = (v / length for v in axis)
            rotation = mathx.angle_axis(turn["offset"], [y, -z, -x])  # body axis to Unity
            for key in ("eyeForward", "eyeUp"):
                description[key] = [round(v, 6) for v in mathx.rotate(rotation, description[key])]


def _check_sight_down(hook):
    forward = hook.get("unityForward")
    if forward is None:
        raise SpecError("the bomb aimer sidecar has no CAMERAAIM direction; re-export it with "
                        "il2_cockpit.py --role bombardier")
    if abs(forward[1] - SIGHT_DOWN[1]) > SIGHT_DOWN_TOLERANCE:
        raise SpecError(f"the bomb aimer's CAMERAAIM looks along {forward}, not straight down; the bombsight view "
                        "cannot use this eyepiece")


def _reticles(source):
    """The reticle materials the class's dimmer works (getReticleMatName and the ones its toggleReticleBrightness
    adds, e.g. the K-14's gyro reticle); older sidecars name the first only."""
    names = list(source.get("reticleMaterials") or [])
    if not names and source.get("reticleMaterial"):
        names.append(source["reticleMaterial"])
    return set(names)


def _sight_controls(nodes, gyro):
    """Default tags of the gunsight controls on the parts they belong to; the spec's own entries replace them."""
    controls = []
    for control, name, offset in SIGHT_ANCHORS + (GYRO_ANCHORS if gyro else ()):
        node = nodes.get(name.lower())
        if node is not None:
            controls.append({"control": control, "node": node["name"], "labelOffset": offset})
    return controls


def convert(directory, weapons=None, guns=None, role="pilot", airframe=None, turret=None):
    """(description as plain data, node names of the model). weapons: the spec's weapon entries and guns its
    cockpit.guns, which tie the class's gun hooks to them (il2_instruments.gun_entries). role: a cockpit.Position role.
    A bomb aimer's CAMERAAIM is the bombsight's eyepiece (its class's doToggleAim puts the head there) and becomes the
    aimEye with or without a reticle material. A gunner's eye rides its CAMERA hook's chunk and has no head limits or
    gunsight lean; airframe (node names) filters the nodes it hides, and turret is the index of the turret it mans,
    which must be the one its class mans (aiTuretNum: IL-2's turret order is the airframe's)."""
    if role not in ROLES:
        raise ValueError(f"role is one of {ROLES}, got {role!r}")
    has_sight = role == "bombAimer"
    is_gunner = role == "gunner"
    names = [n for n in os.listdir(directory) if n.endswith(".cockpit.json")]
    if len(names) != 1:
        raise SpecError(f"cockpit.export: {directory} needs exactly one <type>.cockpit.json")
    kind = names[0][:-len(".cockpit.json")]
    sidecar = _load(os.path.join(directory, names[0]))
    rows = _load(os.path.join(directory, "materials.json"))
    nodes = gltf_nodes(os.path.join(directory, kind + ".glb"))

    hooks = (sidecar.get("hooks") or {}).get("camera") or {}
    known = {n["name"].lower(): n for n in nodes}
    source = sidecar.get("class") or {}
    reticles = _reticles(source)
    night = (sidecar.get("materials") or {}).get("night") or []
    description = {
        "model": f"{kind}.fbx", "textures": "Textures", "worldNear": WORLD_NEAR,
        "hiddenNodes": [n["name"] for n in nodes if n["hidden"]],
        "materials": [_material(row, reticles, night) for row in rows],
    }
    if is_gunner:
        gunner = sidecar.get("gunner")
        if gunner is None:
            raise SpecError("the sidecar has no gunner block; export it with il2_cockpit.py --role gunner")
        if turret != gunner.get("aiTurret"):
            raise SpecError(f"turret {turret}: the class {source.get('class')} mans IL-2 turret {gunner.get('aiTurret')}, "
                            "and the airframe's turrets follow IL-2's order")
        sidecar = own_gun(sidecar, turret)
        eye, node, forward, up = _gunner_eye(hooks, known)
        description.update(eye=eye, eyeNode=node, eyeForward=forward, eyeUp=up,
                           look={"azimuth": 0.0, "up": 0.0, "down": 0.0},
                           hideAirframe=gunner_hidden(gunner, airframe))
        # The class's normZN: the world's near plane from the gunner's eye.
        if (gunner.get("normZN") or 0) >= MIN_WORLD_NEAR:
            description["worldNear"] = gunner["normZN"]
    else:
        limits = source.get("lookLimits") or {}
        missing = [key for key in LOOK_LIMITS if key not in limits]
        if missing:
            raise SpecError(f"the cockpit sidecar's class.lookLimits lacks {', '.join(missing)}; re-export the cockpit")
        description.update(eye=_eye(hooks, rows),
                           look={"azimuth": limits["minMaxAzimut"], "up": limits["maxTangage"],
                                 "down": -limits["minTangage"]})
    # The gunsight view (CockpitPilot.doToggleAim): the head on CAMERAAIM, the world's near plane at gsZN when the
    # class sets one. Only a cockpit that draws a reticle has a sight to lean to.
    has_reticle = any(m["surface"] == "Reticle" for m in description["materials"])
    aim = (hooks.get("CAMERAAIM") or {}).get("unity")
    if aim and has_sight:
        _check_sight_down(hooks["CAMERAAIM"])
    if aim and (has_reticle or has_sight) and not is_gunner:
        description["aimEye"] = list(aim)
        if (source.get("gsZN") or 0) > 0:
            description["aimWorldNear"] = source["gsZN"]
    # A telescope sight (CockpitSBD3, CockpitD3A1): no reticle on a glass, but the class's own gunsight view
    # (doSetSimpleUse) shows its sight box once the head is on CAMERAAIM and sets IL-2's horizontal field of view.
    view = source.get("aimView")
    telescope = view if view and aim and not has_reticle and role == "pilot" else None
    if telescope:
        description["telescope"] = {"eye": list(aim), "fov": telescope.get("fov") or 0.0}
        if (source.get("gsZN") or 0) > 0:
            description["aimWorldNear"] = source["gsZN"]
    gyro = bool(source.get("gyroSight"))
    description["gyroSight"] = gyro
    # The head out of the open canopy (CockpitPilot's head-up hook, HookPilot.doUp): the head on CAMERAUP.
    up = (hooks.get("CAMERAUP") or {}).get("unity")
    if up and not is_gunner:
        description["upEye"] = list(up)

    # The class code and the model disagree on case here and there (IL-2 chunk names ignore it), and the code names
    # parts a variant's model may not have (known, above).
    entries = il2_instruments.gun_entries(sidecar, weapons, guns)
    moving, skipped = il2_instruments.bindings(sidecar, entries)
    switched, unswitched = il2_instruments.switches(sidecar, entries)
    skipped.update(unswitched)
    scrolls, unscrolled = il2_instruments.material_offsets(sidecar, entries, rows)
    description["materialOffsets"] = scrolls
    skipped.update({"material " + name: reason for name, reason in unscrolled.items()})
    description["needles"], description["switches"] = [], []
    for name, value in moving.items():
        if name.lower() in known:
            description["needles"].append(dict(value, node=known[name.lower()]["name"]))
        else:
            skipped[name] = "not in the model"
    if is_gunner:
        _rest_view(description, sidecar.get("nodes", []))
    description["pressureModels"] = il2_instruments.pressure_models(description["needles"])
    # The rpm the class's rpmGeneratedPressure loses a frame rolled past 110 deg (2 in most classes, 0.5 in
    # CockpitCW_21), when the exporter found it; the description's default otherwise.
    drain = source.get("pumpInvertedDrain")
    if drain is not None:
        description["pumpInvertedDrainRpmPerFrame"] = drain
    for name, value in switched.items():
        node = known.get(name.lower())
        if node is None or not node["mesh"]:
            skipped[name] = "nothing to draw"
        else:
            description["switches"].append(dict(value, node=node["name"]))
    # The telescope's sight box draws only while the head is on the sight (leave() hides it again).
    for name in (telescope or {}).get("show") or []:
        node = known.get(name.lower())
        if node is None or not node["mesh"]:
            skipped[name] = "nothing to draw"
        else:
            description["switches"] = [s for s in description["switches"] if s["node"] != node["name"]]
            description["switches"].append({"node": node["name"], "channel": GUNSIGHT_VIEW, "index": 0,
                                            "min": 1.0, "max": EVER, "conditions": []})
    if gyro:
        drawn = {name: node["name"] for name, node in known.items() if node["mesh"]}
        gyro_needles, gyro_switches = il2_instruments.gyro_sight(drawn)
        description["needles"] = [n for n in description["needles"] if n["node"] not in gyro_needles] + \
            [dict(value, node=name) for name, value in gyro_needles.items()]
        description["switches"] = [s for s in description["switches"] if s["node"] not in gyro_switches] + \
            [dict(value, node=name) for name, value in gyro_switches.items()]
        bound = {name.lower() for name in list(gyro_needles) + list(gyro_switches)}
        for name in list(skipped):
            if name.lower() in bound:
                del skipped[name]
    if has_reticle and not is_gunner:
        description["controls"] = _sight_controls(known, gyro)
    description["skipped"] = skipped
    return description, [n["name"] for n in nodes]

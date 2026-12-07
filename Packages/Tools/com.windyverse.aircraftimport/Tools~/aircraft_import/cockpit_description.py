"""Our cockpit description: what a cockpit is, whatever it was modelled with. A converter (il2_cockpit_desc.py) or an
author writes it, the spec lays its own entries on top, and it becomes the CockpitData asset.

{"model": "X.fbx", "textures": "Textures",
 "eye": [x, y, z], "look": {"azimuth": 135, "up": 85, "down": 60}, "night": {"dawn": 6, "dusk": 18.5},
 "worldNear": 1.2,
 "hideAirframe": [airframe node], "hiddenNodes": [cockpit node off at start],
 "materials": [{"name", "texture", "normal", "mask", "color", "wrap", "surface", "cutoff", "depthWrite", "night",
                "glow"}],
 "needles": [{"node", "turns": [{"axis", "offset", "inputs": [INPUT]}]}
             or {"node", "axis", "offset", "channel", "index", "input": [..], "angle": [..], ..}],
 "switches": [{"node", "channel", "index", "min", "max", "glow"}]}
INPUT = {"channel", "index", "curve": [[value, degrees], ..], "extrapolate", "repeat", "smoothTime", "isAngle"}

look (degrees left / right, up, down) is required; the other blocks may be left out.
worldNear: the world camera's near plane behind the cockpit, metres (the cockpit itself draws on its own overlay); no
airframe part outside the cockpit model may come closer to the eye.
Channel names are those of CockpitChannels (CockpitData's validation in the editor knows them)."""
from .spec import SpecError

# eCockpitSurface
SURFACES = ("Opaque", "Cutout", "Blend", "Additive", "Hidden", "Mask", "Reticle")
LOOK = ("azimuth", "up", "down")
# A switch bound that is never reached.
EVER = 1e9
# CameraNearClip.CockpitWorld: IL-2's world near plane (Main3D ZNEAR), for a cockpit that names none;
# CockpitData.MinWorldNearClip.
WORLD_NEAR = 1.2
MIN_WORLD_NEAR = 0.05

TOP = "model textures eye look night worldNear hideAirframe hiddenNodes materials needles switches skipped"
MATERIAL = "name texture normal mask color wrap surface cutoff depthWrite night glow"
INPUT = "channel index curve extrapolate repeat smoothTime isAngle"
TURN = "axis offset inputs"
NEEDLE = "node turns"
DIAL = "node axis offset channel index input angle extrapolate repeat smoothTime isAngle"
SWITCH = "node channel index min max glow"


def _keys(value, allowed, where):
    if not isinstance(value, dict):
        raise SpecError(f"{where}: expected an object, got {value!r}")
    unknown = sorted(set(value) - set(allowed.split()))
    if unknown:
        raise SpecError(f"{where}: unknown key(s) {', '.join(unknown)} (known: {allowed})")


def _number(value, where, low=None):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise SpecError(f"{where}: expected a number, got {value!r}")
    if low is not None and value < low:
        raise SpecError(f"{where}: {value} is below {low}")
    return value


def _name(value, where):
    if not isinstance(value, str) or not value:
        raise SpecError(f"{where}: expected a name, got {value!r}")
    return value


def _vector(value, where, size=3):
    if not isinstance(value, list) or len(value) != size:
        raise SpecError(f"{where}: expected {size} numbers, got {value!r}")
    return [_number(v, where) for v in value]


def _input(source, where):
    _keys(source, INPUT, where)
    curve = source.get("curve")
    if not isinstance(curve, list) or len(curve) < 2:
        raise SpecError(f"{where}: a curve needs two points or more")
    curve = [_vector(p, f"{where}.curve", 2) for p in curve]
    if any(b[0] < a[0] for a, b in zip(curve, curve[1:])):
        raise SpecError(f"{where}: the curve's values have to ascend")
    channel = _name(source.get("channel"), f"{where}.channel")
    return {"channel": channel, "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "curve": curve,
            "extrapolate": bool(source.get("extrapolate", False)),
            "repeat": _number(source.get("repeat", 0.0), f"{where}.repeat", 0),
            "smoothTime": _number(source.get("smoothTime", 0.0), f"{where}.smoothTime", 0),
            "isAngle": bool(source.get("isAngle", channel == "Heading"))}


def _turn(source, where):
    _keys(source, TURN, where)
    axis = _vector(source.get("axis"), f"{where}.axis")
    if sum(a * a for a in axis) < 0.5:
        raise SpecError(f"{where}: the axis is zero")
    inputs = [_input(v, f"{where}.inputs[{i}]") for i, v in enumerate(source.get("inputs") or [])]
    return {"axis": axis, "offset": _number(source.get("offset", 0.0), f"{where}.offset"), "inputs": inputs}


def needle(source, where):
    """A needle in full form; the dial shorthand pairs input values with angles about one axis."""
    if "turns" in source or "channel" not in source:
        _keys(source, NEEDLE, where)
        turns = source.get("turns")
        if not turns:
            raise SpecError(f"{where}: a needle needs turns, or axis / channel / input / angle")
        return {"node": _name(source.get("node"), f"{where}.node"),
                "turns": [_turn(t, f"{where}.turns[{i}]") for i, t in enumerate(turns)]}
    _keys(source, DIAL, where)
    values, angles = source.get("input"), source.get("angle")
    if not isinstance(values, list) or not isinstance(angles, list) or len(values) != len(angles):
        raise SpecError(f"{where}: input and angle are lists of the same length")
    entry = {k: source[k] for k in ("channel", "index", "extrapolate", "repeat", "smoothTime", "isAngle")
             if k in source}
    entry["curve"] = [[v, a] for v, a in zip(values, angles)]
    return {"node": _name(source.get("node"), f"{where}.node"),
            "turns": [_turn({"axis": source.get("axis"), "offset": source.get("offset", 0.0), "inputs": [entry]},
                            where)]}


def switch(source, where):
    _keys(source, SWITCH, where)
    low = _number(source.get("min", -EVER), f"{where}.min")
    high = _number(source.get("max", EVER), f"{where}.max")
    if low > high:
        raise SpecError(f"{where}: min {low} is above max {high}")
    return {"node": _name(source.get("node"), f"{where}.node"),
            "channel": _name(source.get("channel"), f"{where}.channel"),
            "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "min": low, "max": high,
            "glow": _number(source.get("glow", 0.0), f"{where}.glow", 0)}


def _material(source, where):
    _keys(source, MATERIAL, where)
    kind = source.get("surface", "Opaque")
    if kind not in SURFACES:
        raise SpecError(f"{where}: surface is one of {', '.join(SURFACES)}, got {kind!r}")
    row = {"name": _name(source.get("name"), f"{where}.name"), "surface": kind,
           "cutoff": _number(source.get("cutoff", 0.5 if kind == "Cutout" else 0.0), f"{where}.cutoff", 0),
           "depthWrite": bool(source.get("depthWrite", kind in ("Opaque", "Cutout"))),
           "night": bool(source.get("night", False)), "glow": _number(source.get("glow", 0.0), f"{where}.glow", 0),
           "color": _vector(source.get("color", [1, 1, 1, 1]), f"{where}.color", 4)}
    for key in ("texture", "normal", "mask", "wrap"):
        if source.get(key):
            row[key] = source[key]
    return row


def parse(data, where):
    """The description with every field checked and defaulted."""
    _keys(data, TOP, where)
    look, night = data.get("look") or {}, data.get("night") or {}
    _keys(look, "azimuth up down", f"{where}.look")
    missing = [key for key in LOOK if key not in look]
    if missing:
        raise SpecError(f"{where}.look: {', '.join(missing)} missing (degrees; required)")
    _keys(night, "dawn dusk", f"{where}.night")
    materials = [_material(m, f"{where}.materials[{i}]") for i, m in enumerate(data.get("materials") or [])]
    if not materials:
        raise SpecError(f"{where}: no materials")
    names = [m["name"] for m in materials]
    twice = sorted({n for n in names if names.count(n) > 1})
    if twice:
        raise SpecError(f"{where}: material(s) listed twice: {', '.join(twice)}")
    return {"model": _name(data.get("model"), f"{where}.model"), "textures": data.get("textures", "Textures"),
            "eye": _vector(data.get("eye"), f"{where}.eye"),
            "look": {key: _number(look[key], f"{where}.look.{key}") for key in LOOK},
            "night": {"dawn": night.get("dawn", 6.0), "dusk": night.get("dusk", 18.5)},
            "worldNear": _number(data.get("worldNear", WORLD_NEAR), f"{where}.worldNear", MIN_WORLD_NEAR),
            "hideAirframe": list(data.get("hideAirframe") or []), "hiddenNodes": list(data.get("hiddenNodes") or []),
            "materials": materials,
            "needles": [needle(n, f"{where}.needles[{i}]") for i, n in enumerate(data.get("needles") or [])],
            "switches": [switch(s, f"{where}.switches[{i}]") for i, s in enumerate(data.get("switches") or [])],
            "skipped": dict(data.get("skipped") or {})}


def override(description, spec_cockpit, nodes=None):
    """The spec's entries over the description's. A needle or switch entry replaces everything its node had;
    {"node": .., "remove": true} only removes. nodes, when the source knows them, fixes the case of names."""
    known = {n.lower(): n for n in nodes or []}

    def resolve(name, where):
        if not known:
            return name
        if name.lower() not in known:
            raise SpecError(f"{where}: node {name} is not in the cockpit model")
        return known[name.lower()]

    for key, parse_entry in (("needles", needle), ("switches", switch)):
        entries = spec_cockpit.get(key) or []
        replaced, added = set(), []
        for i, entry in enumerate(entries):
            where = f"cockpit.{key}[{i}]"
            if not isinstance(entry, dict):
                raise SpecError(f"{where}: expected an object")
            node = resolve(_name(entry.get("node"), f"{where}.node"), where)
            replaced.add(node.lower())
            if entry.get("remove"):
                _keys(entry, "node remove", where)
                continue
            added.append(parse_entry(dict(entry, node=node), where))
        if entries:
            description[key] = [e for e in description[key] if e["node"].lower() not in replaced] + added
            for name in list(description["skipped"]):
                if name.lower() in replaced:
                    del description["skipped"][name]
    if "eye" in spec_cockpit:
        description["eye"] = _vector(spec_cockpit["eye"], "cockpit.eye")
    if "worldNear" in spec_cockpit:
        description["worldNear"] = _number(spec_cockpit["worldNear"], "cockpit.worldNear", MIN_WORLD_NEAR)
    if "hide" in spec_cockpit:
        description["hideAirframe"] = list(spec_cockpit["hide"])
    if "night" in spec_cockpit:
        _keys(spec_cockpit["night"], "dawn dusk", "cockpit.night")
        description["night"].update(spec_cockpit["night"])
    return description

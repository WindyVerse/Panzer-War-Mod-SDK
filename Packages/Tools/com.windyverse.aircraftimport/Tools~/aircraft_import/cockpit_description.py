"""Our cockpit description: what a cockpit is, whatever it was modelled with. A converter (il2_cockpit_desc.py) or an
author writes it, the spec lays its own entries on top, and it becomes the CockpitData asset.

{"model": "X.fbx", "textures": "Textures",
 "eye": [x, y, z], "look": {"azimuth": 135, "up": 85, "down": 60}, "night": {"dawn": 6, "dusk": 18.5},
 "worldNear": 1.2,
 "hideAirframe": [airframe node], "hiddenNodes": [cockpit node off at start],
 "materials": [{"name", "texture", "normal", "mask", "color", "wrap", "surface", "cutoff", "depthWrite", "night",
                "glow"}],
 "needles": [{"node", "turns": [{"axis", "offset", "inputs": [INPUT]}],
              "slides": [{"axis", "offset", "inputs": [INPUT]}]}
             or {"node", "axis", "offset", "channel", "index", "input": [..], "angle": [..], ..}],
 "switches": [{"node", "channel", "index", "min", "max", "glow"}],
 "controls": [{"control", "engine", "node", "labelOffset": [x, y], "point": [x, y, z]}],
 "pressureModels": [{"name", "engine", "offset", "oilTemperature": "Inlet" | "Outlet", "temperatureCurve",
                     "extrapolateTemperature", "rpmCurve", "readinessPower"}]}
INPUT = {"channel", "index", "curve": [[value, degrees], ..], "extrapolate", "repeat", "smoothTime", "isAngle"}
A control names a cockpit part the player clicks in the cockpit control mode (eCockpitControl); labelOffset is the tag
centre from the part's projected point in panel units (x right, y down), and a given point is a node-local anchor in
place of the node's mesh bounds centre. engine (optional, 1..4) makes a Throttle or Engine control one engine's own
lever on a multi-engine aircraft; without it the control is the aircraft's.
A pressure model reads offset + temperature curve x rpm curve x readiness ^ readinessPower (an empty curve counts as
1); an input on channel ModeledPressure names its entry with "model" in place of an index.

A turn's curve gives degrees, a slide's metres along the node's local axis; a needle may have either or both.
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
# Channels whose two ends meet, so damping takes the short way round.
ANGLES = ("Heading", "RollAttitude")
# CockpitChannels.ModeledPressure and eCockpitOilTemperature.
MODELED = "ModeledPressure"
OIL_TEMPERATURES = ("Inlet", "Outlet")
# eCockpitControl in its stored order; controls are appended only.
CONTROLS = ("Gear", "Flaps", "Engine", "Wep", "Throttle", "ElevatorTrim", "AileronTrim", "RudderTrim", "WingFold",
            "TailwheelLock", "Radiator", "DropTank", "ParkingBrake", "PropPitch", "Mixture", "Magnetos", "Supercharger")
# Controls a multi-engine cockpit has one of per engine (CockpitControlAnchor.HasEngineLevers), engines 1..MAX_ENGINE.
ENGINE_CONTROLS = ("Throttle", "Engine")
MAX_ENGINE = 4

TOP = ("model textures eye look night worldNear hideAirframe hiddenNodes materials needles switches controls "
       "pressureModels skipped")
PRESSURE = "name engine offset oilTemperature temperatureCurve extrapolateTemperature rpmCurve readinessPower"
CONTROL = "control engine node labelOffset point"
MATERIAL = "name texture normal mask color wrap surface cutoff depthWrite night glow"
INPUT = "channel index model curve extrapolate repeat smoothTime isAngle"
TURN = "axis offset inputs"
NEEDLE = "node turns slides"
DIAL = "node axis offset channel index model input angle extrapolate repeat smoothTime isAngle"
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
    model = {}
    if channel == MODELED:
        model["model"] = _name(source.get("model"), f"{where}.model")
    elif "model" in source:
        raise SpecError(f"{where}: model belongs to channel {MODELED}")
    return {**model, "channel": channel, "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "curve": curve,
            "extrapolate": bool(source.get("extrapolate", False)),
            "repeat": _number(source.get("repeat", 0.0), f"{where}.repeat", 0),
            "smoothTime": _number(source.get("smoothTime", 0.0), f"{where}.smoothTime", 0),
            "isAngle": bool(source.get("isAngle", channel in ANGLES))}


def _turn(source, where):
    _keys(source, TURN, where)
    axis = _vector(source.get("axis"), f"{where}.axis")
    if sum(a * a for a in axis) < 0.5:
        raise SpecError(f"{where}: the axis is zero")
    inputs = [_input(v, f"{where}.inputs[{i}]") for i, v in enumerate(source.get("inputs") or [])]
    return {"axis": axis, "offset": _number(source.get("offset", 0.0), f"{where}.offset"), "inputs": inputs}


def _motions(source, key, where):
    return [_turn(t, f"{where}.{key}[{i}]") for i, t in enumerate(source.get(key) or [])]


def needle(source, where):
    """A needle in full form; the dial shorthand pairs input values with angles about one axis."""
    if "turns" in source or "slides" in source or "channel" not in source:
        _keys(source, NEEDLE, where)
        turns, slides = _motions(source, "turns", where), _motions(source, "slides", where)
        if not turns and not slides:
            raise SpecError(f"{where}: a needle needs turns or slides, or axis / channel / input / angle")
        return {"node": _name(source.get("node"), f"{where}.node"), "turns": turns, "slides": slides}
    _keys(source, DIAL, where)
    values, angles = source.get("input"), source.get("angle")
    if not isinstance(values, list) or not isinstance(angles, list) or len(values) != len(angles):
        raise SpecError(f"{where}: input and angle are lists of the same length")
    entry = {k: source[k] for k in ("channel", "index", "model", "extrapolate", "repeat", "smoothTime", "isAngle")
             if k in source}
    entry["curve"] = [[v, a] for v, a in zip(values, angles)]
    return {"node": _name(source.get("node"), f"{where}.node"),
            "turns": [_turn({"axis": source.get("axis"), "offset": source.get("offset", 0.0), "inputs": [entry]},
                            where)],
            "slides": []}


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


def _curve(value, where):
    if not isinstance(value, list) or len(value) == 1:
        raise SpecError(f"{where}: expected no points or two and more")
    points = [_vector(p, where, 2) for p in value]
    if any(b[0] < a[0] for a, b in zip(points, points[1:])):
        raise SpecError(f"{where}: the curve's values have to ascend")
    return points


def control(source, where):
    _keys(source, CONTROL, where)
    kind = source.get("control")
    if kind not in CONTROLS:
        raise SpecError(f"{where}: control is one of {', '.join(CONTROLS)}, got {kind!r}")
    entry = {"control": kind, "node": _name(source.get("node"), f"{where}.node"),
             "labelOffset": _vector(source.get("labelOffset"), f"{where}.labelOffset", 2)}
    engine = source.get("engine", 0)
    if not isinstance(engine, int) or isinstance(engine, bool) or not 0 <= engine <= MAX_ENGINE:
        raise SpecError(f"{where}.engine: a whole number 0..{MAX_ENGINE}, got {engine!r}")
    if engine and kind not in ENGINE_CONTROLS:
        raise SpecError(f"{where}.engine: only {', '.join(ENGINE_CONTROLS)} have one lever per engine")
    if engine:
        entry["engine"] = engine
    if "point" in source:
        entry["point"] = _vector(source["point"], f"{where}.point")
    return entry


def _control_key(entry):
    """A control and its engine: one engine's lever is its own entry."""
    engine = entry.get("engine", 0)
    return f"{entry['control']}#{engine}" if engine else entry["control"]


def _controls(entries, where):
    controls = [control(c, f"{where}[{i}]") for i, c in enumerate(entries or [])]
    kinds = [_control_key(c) for c in controls]
    twice = sorted({k for k in kinds if kinds.count(k) > 1})
    if twice:
        raise SpecError(f"{where}: control(s) listed twice: {', '.join(twice)}")
    return controls


def pressure_model(source, where):
    _keys(source, PRESSURE, where)
    side = source.get("oilTemperature", "Inlet")
    if side not in OIL_TEMPERATURES:
        raise SpecError(f"{where}: oilTemperature is one of {', '.join(OIL_TEMPERATURES)}, got {side!r}")
    power = source.get("readinessPower", 0)
    if power not in (0, 1, 2):
        raise SpecError(f"{where}: readinessPower is 0, 1 or 2, got {power!r}")
    return {"name": _name(source.get("name"), f"{where}.name"),
            "engine": int(_number(source.get("engine", 0), f"{where}.engine", 0)),
            "offset": _number(source.get("offset", 0.0), f"{where}.offset"), "oilTemperature": side,
            "temperatureCurve": _curve(source.get("temperatureCurve", []), f"{where}.temperatureCurve"),
            "extrapolateTemperature": bool(source.get("extrapolateTemperature", False)),
            "rpmCurve": _curve(source.get("rpmCurve", []), f"{where}.rpmCurve"), "readinessPower": int(power)}


def _pressure_models(entries, where):
    models = [pressure_model(m, f"{where}[{i}]") for i, m in enumerate(entries or [])]
    names = [m["name"] for m in models]
    twice = sorted({n for n in names if names.count(n) > 1})
    if twice:
        raise SpecError(f"{where}: model(s) listed twice: {', '.join(twice)}")
    return models


def _check_models(description, where):
    names = {m["name"] for m in description["pressureModels"]}
    for entry in description["needles"]:
        for motion in entry["turns"] + entry["slides"]:
            for used in motion["inputs"]:
                if used["channel"] == MODELED and used["model"] not in names:
                    raise SpecError(f"{where}: {entry['node']} reads the pressure model {used['model']!r}, which is "
                                    "not in pressureModels")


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
    description = {"model": _name(data.get("model"), f"{where}.model"), "textures": data.get("textures", "Textures"),
            "eye": _vector(data.get("eye"), f"{where}.eye"),
            "look": {key: _number(look[key], f"{where}.look.{key}") for key in LOOK},
            "night": {"dawn": night.get("dawn", 6.0), "dusk": night.get("dusk", 18.5)},
            "worldNear": _number(data.get("worldNear", WORLD_NEAR), f"{where}.worldNear", MIN_WORLD_NEAR),
            "hideAirframe": list(data.get("hideAirframe") or []), "hiddenNodes": list(data.get("hiddenNodes") or []),
            "materials": materials,
            "needles": [needle(n, f"{where}.needles[{i}]") for i, n in enumerate(data.get("needles") or [])],
            "switches": [switch(s, f"{where}.switches[{i}]") for i, s in enumerate(data.get("switches") or [])],
            "controls": _controls(data.get("controls"), f"{where}.controls"),
            "pressureModels": _pressure_models(data.get("pressureModels"), f"{where}.pressureModels"),
            "skipped": dict(data.get("skipped") or {})}
    return description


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
    # The spec's control replaces the one of the same kind (and fixes the case of its node), a new kind is added.
    own = _controls(spec_cockpit.get("controls"), "cockpit.controls")
    if own:
        for i, entry in enumerate(own):
            entry["node"] = resolve(entry["node"], f"cockpit.controls[{i}]")
        by_control = {_control_key(c): c for c in own}
        merged = [by_control.pop(_control_key(c), c) for c in description["controls"]]
        description["controls"] = merged + list(by_control.values())
    # A spec's model replaces the one of the same name; a new name is added.
    own = _pressure_models(spec_cockpit.get("pressureModels"), "cockpit.pressureModels")
    if own:
        named = {m["name"]: m for m in own}
        merged = [named.pop(m["name"], m) for m in description["pressureModels"]]
        description["pressureModels"] = merged + list(named.values())
    _check_models(description, "cockpit")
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

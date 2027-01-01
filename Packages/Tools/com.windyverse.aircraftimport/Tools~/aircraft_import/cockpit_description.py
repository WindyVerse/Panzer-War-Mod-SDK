"""Our cockpit description: what a cockpit is, whatever it was modelled with. A converter (il2_cockpit_desc.py) or an
author writes it, the spec lays its own entries on top, and it becomes the CockpitData asset.

{"model": "X.fbx", "textures": "Textures",
 "eye": [x, y, z], "look": {"azimuth": 135, "up": 85, "down": 60}, "night": {"dawn": 6, "dusk": 18.5},
 "worldNear": 1.2, "aimEye": [x, y, z], "aimWorldNear": 1.2, "telescope": {"eye": [x, y, z], "fov": 31},
 "gyroSight": false,
 "eyeNode": "<node the eye rides>", "eyeForward": [x, y, z], "eyeUp": [x, y, z],
 "hideAirframe": [airframe node], "hiddenNodes": [cockpit node off at start],
 "materials": [{"name", "texture", "normal", "mask", "color", "wrap", "surface", "cutoff", "depthWrite", "night",
                "glow"}],
 "needles": [{"node", "turns": [{"axis", "offset", "inputs": [INPUT]}],
              "slides": [{"axis", "offset", "inputs": [INPUT]}]}
             or {"node", "axis", "offset", "channel", "index", "input": [..], "angle": [..], ..}],
 "switches": [{"node", "channel", "index", "min", "max", "glow", "conditions": [CLAUSE]}],
 "controls": [{"control", "engine", "node", "labelOffset": [x, y], "point": [x, y, z]}],
 "pressureModels": [{"name", "engine", "offset", "oilTemperature": "Inlet" | "Outlet", "temperatureCurve",
                     "extrapolateTemperature", "rpmCurve", "rpmThroughPump", "readinessPower"}],
 "pumpInvertedDrainRpmPerFrame": 2,
 "materialOffsets": [{"material", "axis": "U" | "V", "scale", "inputs": [INPUT]}]}
INPUT = {"channel", "index", "curve": [[value, degrees], ..], "extrapolate", "repeat", "smoothTime", "isAngle", "step",
         "divisor": {"channel", "index", "curve", "extrapolate"},
         "second": {"channel", "index", "curves": [{"at", "curve"}]}}
CLAUSE = {"channel", "index", "min", "max", "or"}
A turn or slide may carry "gate": [CLAUSE]; it moves only while the gate holds (else adds nothing, offset included).
Clauses hold together; one with "or" starts the next alternative. A switch's own channel window is the first clause of
its first alternative and its "conditions" follow it. An input's step reads the channel in whole steps
(step * floor(value / step)); its divisor reads value / divisor's curve of another channel (a reading at or below 0
divides to the curve's end when the value is above 0, else 0). An input with "second" has no curve of its own: one curve
per value ("at", ascending) of the second channel, all with as many points, blended point by point between two values
and held past the ends (the B-24 waist rod, whose pitch range follows the azimuth). A material offset moves the material's texture by
scale x the inputs' sum along U or V, in the model's UV units.
A control names a cockpit part the player clicks in the cockpit control mode (eCockpitControl); labelOffset is the tag
centre from the part's projected point in panel units (x right, y down), and a given point is a node-local anchor in
place of the node's mesh bounds centre. engine (optional, 1..4) makes a Throttle or Engine control one engine's own
lever on a multi-engine aircraft; without it the control is the aircraft's. Feather exists only per engine.
A pressure model reads offset + temperature curve x rpm curve x readiness ^ readinessPower (an empty curve counts as
1); with rpmThroughPump its rpm curve reads the pressure the engine-driven pump has built (channel PumpRpm) instead of
the present engine speed. An input on channel ModeledPressure names its entry with "model" in place of an index.
pumpInvertedDrainRpmPerFrame: the rpm every engine-driven pump (channel PumpRpm) loses each 30 ms frame while the
aircraft is rolled past 110 deg (PumpPressure; 2 when left out, at least 0).

A turn's curve gives degrees, a slide's metres along the node's local axis; a needle may have either or both.
look (degrees left / right, up, down) is required; the other blocks may be left out.
worldNear: the world camera's near plane behind the cockpit, metres (the cockpit itself draws on its own overlay); no
airframe part outside the cockpit model may come closer to the eye.
aimEye: the eye leaned onto the gunsight (the gunsight view; none without it), aimWorldNear the world's near plane there
(worldNear when left out). telescope: a telescope sight with no reticle on a glass (the SBD-3's, the D3A1's): the
gunsight view leans to its eye and, once there, sets fov (horizontal degrees, IL-2's FOVX; 0 keeps the view's own) and
turns on the switches on channel GunsightView (its sight box). upEye: the head out of the open canopy (none: the game leans a small fixed way). gyroSight: the cockpit's gunsight is a gyro sight whose parts follow the Sight* channels.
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
ANGLES = ("Heading", "RollAttitude", "HeadingBug", "WaypointBearing", "WaypointDeviation", "RadioCompassBearing")
# PumpPressure.DefaultInvertedDrainRpmPerFrame: what most of the original game's cockpits drain a pump by, inverted.
PUMP_INVERTED_DRAIN = 2.0
# CockpitChannels.ModeledPressure and eCockpitOilTemperature.
MODELED = "ModeledPressure"
OIL_TEMPERATURES = ("Inlet", "Outlet")
# eCockpitControl in its stored order; controls are appended only.
CONTROLS = ("Gear", "Flaps", "Engine", "Wep", "Throttle", "ElevatorTrim", "AileronTrim", "RudderTrim", "WingFold",
            "TailwheelLock", "Radiator", "DropTank", "ParkingBrake", "PropPitch", "Mixture", "Magnetos", "Supercharger",
            "Feather", "Canopy", "SightBrightness", "SightMode", "SightRange", "SightSpan", "Autopilot", "HeadingBug",
            "Beacon")
# Controls a multi-engine cockpit has one of per engine (CockpitControlAnchor.HasEngineLevers), engines 1..MAX_ENGINE.
ENGINE_CONTROLS = ("Throttle", "Engine", "Feather")
# Controls that exist only per engine.
ENGINE_ONLY_CONTROLS = ("Feather",)
MAX_ENGINE = 4

TOP = ("model textures eye look night worldNear aimEye aimWorldNear telescope upEye gyroSight hideAirframe hiddenNodes "
       "materials needles "
       "switches controls pressureModels pumpInvertedDrainRpmPerFrame materialOffsets skipped eyeNode eyeForward eyeUp")
PRESSURE = ("name engine offset oilTemperature temperatureCurve extrapolateTemperature rpmCurve rpmThroughPump "
            "readinessPower")
CONTROL = "control engine node labelOffset point"
MATERIAL = "name texture normal mask color wrap surface cutoff depthWrite night glow"
INPUT = "channel index model curve extrapolate repeat smoothTime isAngle step divisor second"
TURN = "axis offset inputs gate"
NEEDLE = "node turns slides"
DIAL = "node axis offset channel index model input angle extrapolate repeat smoothTime isAngle"
SWITCH = "node channel index min max glow conditions"
CLAUSE = "channel index min max or"
DIVISOR = "channel index curve extrapolate"
SECOND = "channel index curves"
SECOND_CURVE = "at curve"
MATERIAL_OFFSET = "material axis scale inputs"
TELESCOPE = "eye fov"
# A telescope's horizontal field of view stays below this, degrees.
MAX_FIELD_OF_VIEW = 180
TEXTURE_AXES = ("U", "V")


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


def _points(curve, where):
    if not isinstance(curve, list) or len(curve) < 2:
        raise SpecError(f"{where}: a curve needs two points or more")
    curve = [_vector(p, f"{where}.curve", 2) for p in curve]
    if any(b[0] < a[0] for a, b in zip(curve, curve[1:])):
        raise SpecError(f"{where}: the curve's values have to ascend")
    return curve


def _input(source, where):
    _keys(source, INPUT, where)
    second = None
    if source.get("second") is not None:
        if "curve" in source:
            raise SpecError(f"{where}: an input with a second channel has no curve of its own")
        second = _second(source["second"], f"{where}.second")
        curve = None
    else:
        curve = _points(source.get("curve"), where)
    channel = _name(source.get("channel"), f"{where}.channel")
    model = {}
    if channel == MODELED:
        model["model"] = _name(source.get("model"), f"{where}.model")
    elif "model" in source:
        raise SpecError(f"{where}: model belongs to channel {MODELED}")
    found = {**model, "channel": channel, "index": int(_number(source.get("index", 0), f"{where}.index", 0)),
             "extrapolate": bool(source.get("extrapolate", False)),
             "repeat": _number(source.get("repeat", 0.0), f"{where}.repeat", 0),
             "smoothTime": _number(source.get("smoothTime", 0.0), f"{where}.smoothTime", 0),
             "isAngle": bool(source.get("isAngle", channel in ANGLES))}
    if source.get("step"):
        found["step"] = _number(source["step"], f"{where}.step", 0)
    if source.get("divisor") is not None:
        found["divisor"] = _divisor(source["divisor"], f"{where}.divisor")
    if second is not None:
        found["second"] = second
    else:
        found["curve"] = curve
    return found


def _second(source, where):
    _keys(source, SECOND, where)
    curves = source.get("curves")
    if not isinstance(curves, list) or not curves:
        raise SpecError(f"{where}: a second channel needs one curve or more")
    found = []
    for i, row in enumerate(curves):
        _keys(row, SECOND_CURVE, f"{where}.curves[{i}]")
        found.append({"at": _number(row.get("at"), f"{where}.curves[{i}].at"),
                      "curve": _points(row.get("curve"), f"{where}.curves[{i}]")})
    if any(b["at"] < a["at"] for a, b in zip(found, found[1:])):
        raise SpecError(f"{where}: the curves' values have to ascend")
    if len({len(row["curve"]) for row in found}) != 1:
        raise SpecError(f"{where}: the curves need as many points each")
    return {"channel": _name(source.get("channel"), f"{where}.channel"),
            "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "curves": found}


def _divisor(source, where):
    _keys(source, DIVISOR, where)
    curve = source.get("curve")
    if not isinstance(curve, list) or len(curve) < 2:
        raise SpecError(f"{where}: a curve needs two points or more")
    curve = [_vector(p, f"{where}.curve", 2) for p in curve]
    if any(b[0] < a[0] for a, b in zip(curve, curve[1:])):
        raise SpecError(f"{where}: the curve's values have to ascend")
    return {"channel": _name(source.get("channel"), f"{where}.channel"),
            "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "curve": curve,
            "extrapolate": bool(source.get("extrapolate", False))}


def _clauses(value, where):
    if not isinstance(value, list):
        raise SpecError(f"{where}: expected a list of clauses")
    found = []
    for i, source in enumerate(value):
        at = f"{where}[{i}]"
        _keys(source, CLAUSE, at)
        low, high = _number(source.get("min", -EVER), f"{at}.min"), _number(source.get("max", EVER), f"{at}.max")
        if low > high:
            raise SpecError(f"{at}: min {low} is above max {high}")
        found.append({"channel": _name(source.get("channel"), f"{at}.channel"),
                      "index": int(_number(source.get("index", 0), f"{at}.index", 0)), "min": low, "max": high,
                      "or": bool(source.get("or", False))})
    return found


def material_offset(source, where):
    _keys(source, MATERIAL_OFFSET, where)
    axis = source.get("axis", "V")
    if axis not in TEXTURE_AXES:
        raise SpecError(f"{where}: axis is one of {', '.join(TEXTURE_AXES)}, got {axis!r}")
    inputs = [_input(v, f"{where}.inputs[{i}]") for i, v in enumerate(source.get("inputs") or [])]
    if not inputs:
        raise SpecError(f"{where}: no inputs")
    return {"material": _name(source.get("material"), f"{where}.material"), "axis": axis,
            "scale": _number(source.get("scale", 1.0), f"{where}.scale"), "inputs": inputs}


def _turn(source, where):
    _keys(source, TURN, where)
    axis = _vector(source.get("axis"), f"{where}.axis")
    if sum(a * a for a in axis) < 0.5:
        raise SpecError(f"{where}: the axis is zero")
    inputs = [_input(v, f"{where}.inputs[{i}]") for i, v in enumerate(source.get("inputs") or [])]
    found = {"axis": axis, "offset": _number(source.get("offset", 0.0), f"{where}.offset"), "inputs": inputs}
    if source.get("gate"):
        found["gate"] = _clauses(source["gate"], f"{where}.gate")
    return found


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
    found = {"node": _name(source.get("node"), f"{where}.node"),
             "channel": _name(source.get("channel"), f"{where}.channel"),
             "index": int(_number(source.get("index", 0), f"{where}.index", 0)), "min": low, "max": high,
             "glow": _number(source.get("glow", 0.0), f"{where}.glow", 0)}
    if source.get("conditions"):
        found["conditions"] = _clauses(source["conditions"], f"{where}.conditions")
    return found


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
    if not engine and kind in ENGINE_ONLY_CONTROLS:
        raise SpecError(f"{where}.engine: {kind} is one engine's own control, give its engine 1..{MAX_ENGINE}")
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
            "rpmCurve": _curve(source.get("rpmCurve", []), f"{where}.rpmCurve"),
            "rpmThroughPump": bool(source.get("rpmThroughPump", False)), "readinessPower": int(power)}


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
    world_near = _number(data.get("worldNear", WORLD_NEAR), f"{where}.worldNear", MIN_WORLD_NEAR)
    description = {"model": _name(data.get("model"), f"{where}.model"), "textures": data.get("textures", "Textures"),
            "eye": _vector(data.get("eye"), f"{where}.eye"),
            "look": {key: _number(look[key], f"{where}.look.{key}") for key in LOOK},
            "night": {"dawn": night.get("dawn", 6.0), "dusk": night.get("dusk", 18.5)},
            "worldNear": world_near,
            "aimEye": _vector(data["aimEye"], f"{where}.aimEye") if data.get("aimEye") is not None else None,
            "aimWorldNear": _number(data.get("aimWorldNear", world_near), f"{where}.aimWorldNear", MIN_WORLD_NEAR),
            "telescope": _telescope(data.get("telescope"), f"{where}.telescope"),
            "upEye": _vector(data["upEye"], f"{where}.upEye") if data.get("upEye") is not None else None,
            # The eye rides this node (a gunner's on the gun); the view looks along eyeForward with eyeUp up, both
            # in the model root's axes at rest. Empty: a fixed eye.
            "eyeNode": data.get("eyeNode") or "",
            "eyeForward": _vector(data["eyeForward"], f"{where}.eyeForward") if data.get("eyeNode") else None,
            "eyeUp": _vector(data["eyeUp"], f"{where}.eyeUp") if data.get("eyeNode") else None,
            "gyroSight": bool(data.get("gyroSight", False)),
            "hideAirframe": list(data.get("hideAirframe") or []), "hiddenNodes": list(data.get("hiddenNodes") or []),
            "materials": materials,
            "needles": [needle(n, f"{where}.needles[{i}]") for i, n in enumerate(data.get("needles") or [])],
            "switches": [switch(s, f"{where}.switches[{i}]") for i, s in enumerate(data.get("switches") or [])],
            "controls": _controls(data.get("controls"), f"{where}.controls"),
            "pressureModels": _pressure_models(data.get("pressureModels"), f"{where}.pressureModels"),
            "pumpInvertedDrainRpmPerFrame": _number(data.get("pumpInvertedDrainRpmPerFrame", PUMP_INVERTED_DRAIN),
                                                    f"{where}.pumpInvertedDrainRpmPerFrame", 0),
            "materialOffsets": [material_offset(m, f"{where}.materialOffsets[{i}]")
                                for i, m in enumerate(data.get("materialOffsets") or [])],
            "skipped": dict(data.get("skipped") or {})}
    _check_offsets(description, where)
    return description


def _telescope(value, where):
    if value is None:
        return None
    _keys(value, TELESCOPE, where)
    fov = _number(value.get("fov", 0.0), f"{where}.fov", 0)
    if fov >= MAX_FIELD_OF_VIEW:
        raise SpecError(f"{where}.fov: {fov} is not below {MAX_FIELD_OF_VIEW} degrees")
    return {"eye": _vector(value.get("eye"), f"{where}.eye"), "fov": fov}


def _check_offsets(description, where):
    names = {m["name"] for m in description["materials"]}
    used = [m["material"] for m in description["materialOffsets"]]
    for name in used:
        if name not in names:
            raise SpecError(f"{where}: materialOffsets names {name!r}, which is not in materials")
    twice = sorted({n for n in used if used.count(n) > 1})
    if twice:
        raise SpecError(f"{where}: material offset(s) listed twice: {', '.join(twice)}")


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
    # A spec's material offset replaces the one of the same material.
    own = [material_offset(m, f"cockpit.materialOffsets[{i}]")
           for i, m in enumerate(spec_cockpit.get("materialOffsets") or [])]
    if own:
        named = {m["material"]: m for m in own}
        merged = [named.pop(m["material"], m) for m in description["materialOffsets"]]
        description["materialOffsets"] = merged + list(named.values())
        _check_offsets(description, "cockpit")
    if "eye" in spec_cockpit:
        description["eye"] = _vector(spec_cockpit["eye"], "cockpit.eye")
    if "worldNear" in spec_cockpit:
        description["worldNear"] = _number(spec_cockpit["worldNear"], "cockpit.worldNear", MIN_WORLD_NEAR)
    if "aimEye" in spec_cockpit:
        description["aimEye"] = _vector(spec_cockpit["aimEye"], "cockpit.aimEye")
    if "aimWorldNear" in spec_cockpit:
        description["aimWorldNear"] = _number(spec_cockpit["aimWorldNear"], "cockpit.aimWorldNear", MIN_WORLD_NEAR)
    if "upEye" in spec_cockpit:
        description["upEye"] = _vector(spec_cockpit["upEye"], "cockpit.upEye")
    # A riding eye moved to another node (a gunner's camera rod IL-2 turns with clamps of its own): the eye keeps its
    # rest place and direction and follows that node.
    if "eyeNode" in spec_cockpit:
        if not description.get("eyeNode"):
            raise SpecError("cockpit.eyeNode: the eye of this cockpit rides no node")
        description["eyeNode"] = resolve(_name(spec_cockpit["eyeNode"], "cockpit.eyeNode"), "cockpit.eyeNode")
    if "hide" in spec_cockpit:
        description["hideAirframe"] = list(spec_cockpit["hide"])
    if "initialVisibility" in spec_cockpit:
        visibility = spec_cockpit["initialVisibility"]
        if not isinstance(visibility, dict):
            raise SpecError("cockpit.initialVisibility: expected a map of node names to booleans")
        hidden = {name.lower(): name for name in description["hiddenNodes"]}
        seen = set()
        for name, visible in visibility.items():
            where = f"cockpit.initialVisibility[{name!r}]"
            node = resolve(_name(name, where), where)
            key = node.lower()
            if not isinstance(visible, bool):
                raise SpecError(f"{where}: expected a boolean")
            if key in seen:
                raise SpecError(f"{where}: duplicate node")
            seen.add(key)
            if visible:
                hidden.pop(key, None)
            else:
                hidden[key] = node
        description["hiddenNodes"] = list(hidden.values())
    if "night" in spec_cockpit:
        _keys(spec_cockpit["night"], "dawn dusk", "cockpit.night")
        description["night"].update(spec_cockpit["night"])
    return description

"""IL-2 cockpit code (sidecar `instruments`) -> our generic bindings.

A needle binding moves one node by turns and slides, each [{axis, offset, inputs: [{channel, curve, extrapolate,
repeat, smoothTime, isAngle}]}] in degrees and metres. A switch draws a node only while a channel is within [min, max]; lamps shine with their own colour.
Only here are IL-2 variable names, its chunk frame and its cockpit damage bits known; an expression the parser cannot
express is skipped and reported, never approximated.
"""
import ast
import math
import re

from . import il2_pressure
from .cockpit_description import ANGLES, EVER

# IL-2 chunk angles (yaw about +Z, pitch about -Y, roll about -X, applied roll first) in the imported node's local
# space, where a chunk vector (x, y, z) is (-y, -x, z).
AXES = {"yaw": [0.0, 0.0, -1.0], "pitch": [-1.0, 0.0, 0.0], "roll": [0.0, -1.0, 0.0]}
SLOTS = ("yaw", "pitch", "roll")
# A chunk vector's x, y and z (chunkSetLocate's xyz) as directions in that local space.
SHIFT_AXES = ([0.0, -1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 0.0, 1.0])
TICK = 0.03  # s per IL-2 cockpit update, for the (n * old + new) / (n + 1) smoothing
# A two-valued branch (x > a ? b : c) jumps at its threshold; our curve passes both values within this gap of x.
BRANCH_GAP = 0.001

# name: (channel, index, scale, shift, default smoothing ticks) with value = scale * channel + shift
VARIABLES = {
    "altimeter": ("Altitude", 0, 1.0, 0.0, 0), "ias": ("Airspeed", 0, 1.0, 0.0, 0), "rpm": ("Rpm", 0, 1.0, 0.0, 0),
    "manifold": ("ManifoldPressure", 0, 1.0, 0.0, 0), "pictManifold": ("ManifoldPressure", 0, 1.0, 0.0, 3),
    "oil_in": ("OilTemperatureIn", 0, 1.0, 0.0, 0), "oil_out": ("OilTemperatureOut", 0, 1.0, 0.0, 0),
    "water_out": ("WaterTemperature", 0, 1.0, 0.0, 0), "fuel": ("Fuel", 0, 1.0, 0.0, 0),
    "blade": ("PropBladeAngle", 0, 1.0, 0.0, 0), "magneto": ("MagnetoSwitch", 0, 1.0, 0.0, 0),
    "compressor": ("CompressorStage", 0, 1.0, 0.0, 0), "throttle": ("ThrottleLever", 0, 1.0, 0.0, 10),
    "prop": ("PropLever", 0, 1.0, 0.0, 10), "mix": ("MixtureLever", 0, 1.0, 0.0, 8),
    # The radiator lever's opening and the engine's start stage; the stage is an integer, the lever 0..1.
    "radiator": ("RadiatorOpening", 0, 1.0, 0.0, 0), "engine_stage": ("EngineStage", 0, 1.0, 0.0, 0),
    # The lever a pilot moves (0..1) and the position it has reached are separate readings.
    "flap_lever": ("FlapLever", 0, 1.0, 0.0, 0), "gear_lever": ("GearLever", 0, 1.0, 0.0, 0),
    "gear_l": ("GearPosition", 0, 1.0, 0.0, 0), "gear_r": ("GearPosition", 1, 1.0, 0.0, 0),
    "gear_c": ("GearPosition", 2, 1.0, 0.0, 0), "gear_all": ("GearPosition", 3, 1.0, 0.0, 0),
    # Index 2 is the general brake command; IL-2's getBrake() is the brake that command has reached.
    "brake_all": ("Brake", 2, 1.0, 0.0, 0),
    # w.z: rad/s, nose left positive.
    "turn": ("YawRate", 0, -math.pi / 180.0, 0.0, 12),
    # Orientation.azimut(): the compass heading less 90 degrees.
    "azimuth": ("Heading", 0, 1.0, -90.0, 0), "vspeed": ("VerticalSpeed", 0, 1.0, 0.0, 199),
    "pictAiler": ("StickRoll", 0, 1.0, 0.0, 6), "pictElev": ("StickPitch", 0, 1.0, 0.0, 6),
    "rudder": ("Rudder", 0, 1.0, 0.0, 0), "brake_l": ("Brake", 0, 1.0, 0.0, 0),
    "brake_r": ("Brake", 1, 1.0, 0.0, 0), "tangage": ("PitchAttitude", 0, 1.0, 0.0, 0),
    "kren": ("RollAttitude", 0, 1.0, 0.0, 0), "flap": ("FlapPosition", 0, 1.0, 0.0, 0),
    "trim_ail": ("AileronTrim", 0, 1.0, 0.0, 0), "trim_elev": ("ElevatorTrim", 0, 1.0, 0.0, 0),
    "trim_rud": ("RudderTrim", 0, 1.0, 0.0, 0), "air_temp": ("AirTemperature", 0, 1.0, 0.0, 0),
    "clock": ("ClockHours", 0, 1.0, 0.0, 0),
    # getBall: the slip ball, damped as IL-2 does (3.8e-4 per millisecond).
    "ball": ("SlipBall", 0, 1.0, 0.0, 87),
}
# A reading of one engine keeps that engine in its rewritten name: fm.EI.engines[1].getRPM() is rpm_e1.
ENGINE = r"fm\.EI\.engines\[(\d+)\]\."
ENGINE_TAG = re.compile(r"(\w+)_e(\d+)\Z")
CASTS = r"\(\(Cockpit\w+\)\s*Cockpit\w+\.this\)\.|Cockpit\w+\.this\.|\bthis\.|\((?:float|double)\)"
JAVA_NUMBER = r"(?<![\w.])(\d+(?:\.\d+)?(?:E-?\d+)?)[fd]\b"
REWRITES = (
    (CASTS, ""),
    (JAVA_NUMBER, r"\1"),
    (r"interp\(setNew\.(\w+), setOld\.\1, f\)", r"\1"),
    (r"setNew\.(\w+)\.getDeg\([^()]*\)", r"\1"),
    (r"setNew\.(\w+)", r"\1"),
    (r"Pitot\.Indicator\(fm\.Loc\.z, fm\.getSpeedKMH\(\)\)", "ias"),
    (r"World\.getTimeofDay\(\)", "clock"), (r"getBall\([\d.]+\)", "ball"),
    # Both selector ends must be the same engine, else the pattern leaves the call unbound.
    (rf"Math\.toDegrees\({ENGINE}getPropPhi\(\) - fm\.EI\.engines\[\1\]\.getPropPhiMin\(\)\)", r"blade_e\1"),
    (ENGINE + r"getRPM\(\)", r"rpm_e\1"), (ENGINE + r"getManifoldPressure\(\)", r"manifold_e\1"),
    (ENGINE + "tOilIn", r"oil_in_e\1"), (ENGINE + "tOilOut", r"oil_out_e\1"),
    (ENGINE + "tWaterOut", r"water_out_e\1"),
    (ENGINE + r"getControlMagnetos\(\)", r"magneto_e\1"),
    (ENGINE + r"getControlCompressor\(\)", r"compressor_e\1"),
    (ENGINE + r"getControlThrottle\(\)", r"throttle_e\1"),
    (ENGINE + r"getControlProp\(\)", r"prop_e\1"),
    (ENGINE + r"getControlMix\(\)", r"mix_e\1"),
    (ENGINE + r"getControlRadiator\(\)", r"radiator_e\1"), (ENGINE + r"getStage\(\)", r"engine_stage_e\1"),
    (r"fm\.M\.fuel", "fuel"), (r"fm\.CT\.getRudder\(\)", "rudder"), (r"fm\.CT\.getBrakeL\(\)", "brake_l"),
    (r"fm\.CT\.getBrakeR\(\)", "brake_r"), (r"fm\.Or\.getTangage\(\)", "tangage"), (r"\bw\.z\b", "turn"),
    (r"fm\.Or\.getKren\(\)", "kren"), (r"fm\.CT\.getFlap\(\)", "flap"),
    (r"fm\.CT\.getTrimAileronControl\(\)", "trim_ail"), (r"fm\.CT\.getTrimElevatorControl\(\)", "trim_elev"),
    (r"fm\.CT\.getTrimRudderControl\(\)", "trim_rud"),
    # A lever's command: the throttle lever of one engine, the flap and gear handles.
    (r"fm\.CT\.PowerControlArr\[(\d+)\]", r"throttle_e\1"),
    (r"fm\.CT\.PowerControl\b", "throttle"), (r"fm\.CT\.getPowerControl\(\)", "throttle"),
    (r"fm\.CT\.FlapsControl\b", "flap_lever"), (r"fm\.CT\.GearControl\b", "gear_lever"),
    # A position reached: the legs and the whole undercarriage, and the brake.
    (r"fm\.CT\.getGearL\(\)", "gear_l"), (r"fm\.CT\.getGearR\(\)", "gear_r"),
    (r"fm\.CT\.getGearC\(\)", "gear_c"), (r"fm\.CT\.getGear\(\)", "gear_all"),
    (r"fm\.CT\.getBrake\(\)", "brake_all"), (r"fm\.CT\.BrakeControl\b", "brake_all"),
    # IL-2 derives these fields from the trim the pilot set, so they carry the getters' sign and range.
    (r"fm\.CT\.trimAileron\b", "trim_ail"), (r"fm\.CT\.trimElevator\b", "trim_elev"),
    (r"fm\.CT\.trimRudder\b", "trim_rud"),
    (r"fm\.getVertSpeed\(\)", "vspeed"),
    (r"Pitot\.Indicator\(fm\.Loc\.z, fm\.getSpeed2KMH\(\)\)", "ias"),
    (r"Atmosphere\.temperature\(\s*fm\.Loc\.z\s*\) - 273\.15", "air_temp"),
    (r"\b(\w+) > ([\d.]+) \? (-?[\d.]+) : (-?[\d.]+)", r"step(\1, \2, \3, \4)"),
)
# A setNew field written as its own low-pass of a source: A * setOld.<field> + <source>, or the same divided.
FILTER = re.compile(r"\s*(\d+(?:\.\d+)?)\s*\*\s*setOld\.(\w+)\s*\+\s*(.+)\Z")
FILTER_DIVIDED = re.compile(r"\s*\(\s*(\d+(?:\.\d+)?)\s*\*\s*setOld\.(\w+)\s*\+\s*(.+?)\s*\)\s*\/\s*(\d+(?:\.\d+)?)\s*\Z")


def _normalize(text):
    """The class's own spelling of an expression without casts, receivers and Java literals."""
    text = re.sub(CASTS, "", text)
    return re.sub(JAVA_NUMBER, r"\1", text)


class Unsupported(Exception):
    pass


class Linear:
    """a * channel + b, wrapped into [0, period) when period is set."""

    def __init__(self, name, a, b, period=None):
        self.name, self.a, self.b, self.period = name, a, b, period


class Step:
    def __init__(self, source, threshold, above, below):
        self.source, self.threshold, self.above, self.below = source, threshold, above, below


class Sum:
    """constant + the inputs' curves."""

    def __init__(self, constant=0.0, inputs=()):
        self.constant, self.inputs = constant, list(inputs)


class Parser:
    def __init__(self, tables, ticks, constants, pumps=None):
        self.tables, self.ticks, self.constants = tables, ticks, constants
        # The class's pump pressure fields, and the models of the pressure readings met, by their stand-in name.
        self.pumps, self.pressures = pumps or {}, {}
        # setNew fields resolved to one reading, by name: the same tuple as VARIABLES, with the field's own smoothing.
        self.fields = {}
        # Set when an expression read a class constant: its part then holds a fixed pose.
        self.read_constant = False

    def variable(self, name):
        """(channel, index, scale, shift, ticks) of one reading; an engine tag sets its index."""
        if name in self.fields:
            return self.fields[name]
        tag = ENGINE_TAG.match(name)
        if tag is not None and tag.group(1) in VARIABLES:
            channel, _, scale, shift, ticks = VARIABLES[tag.group(1)]
            return channel, int(tag.group(2)), scale, shift, ticks
        return VARIABLES[name]

    def input(self, name, points, extrapolate=False, repeat=0.0):
        channel, index, _, _, ticks = self.variable(name)
        points = sorted([round(x, 9), round(y, 6)] for x, y in points)
        # A resolved field carries its own smoothing; the class-wide table is keyed for VARIABLES names.
        if name not in self.fields:
            ticks = self.ticks.get(name, ticks)
        found = {"channel": channel, "index": index, "curve": points, "extrapolate": extrapolate, "repeat": round(repeat, 12),
                 "smoothTime": round(ticks * TICK, 3), "isAngle": channel in ANGLES}
        if name in self.pressures:
            found["pressure"] = self.pressures[name]
        return found

    def total(self, value):
        """Any value as degrees."""
        if isinstance(value, float):
            return Sum(value)
        if isinstance(value, Sum):
            return value
        if isinstance(value, Step):
            name, points = self.branch_points(value)
            return Sum(0.0, [self.input(name, points)])
        if isinstance(value, Linear) and value.period is None:
            return Sum(0.0, [self.input(value.name, [(0.0, value.b), (1.0, value.a + value.b)], True)])
        raise Unsupported("not an angle")

    def evaluate(self, node):
        if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
            return float(node.value)
        if isinstance(node, ast.Name):
            if node.id not in VARIABLES and node.id in self.constants:
                self.read_constant = True
                return self.constants[node.id]
            tag = ENGINE_TAG.match(node.id)
            is_engine_reading = tag is not None and tag.group(1) in VARIABLES
            if node.id not in VARIABLES and node.id not in self.fields and not is_engine_reading:
                raise Unsupported(node.id)
            _, _, a, b, _ = self.variable(node.id)
            return Linear(node.id, a, b)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return self.scale(self.evaluate(node.operand), -1.0)
        if isinstance(node, ast.BinOp):
            left, right = self.evaluate(node.left), self.evaluate(node.right)
            if isinstance(node.op, (ast.Add, ast.Sub)):
                return self.add(left, self.scale(right, -1.0) if isinstance(node.op, ast.Sub) else right)
            if isinstance(node.op, ast.Mult):
                if isinstance(left, float):
                    left, right = right, left
                if isinstance(right, float):
                    return self.scale(left, right)
            if isinstance(node.op, ast.Div) and isinstance(right, float):
                return self.scale(left, 1.0 / right)
            if isinstance(node.op, ast.Mod) and isinstance(left, Linear) and isinstance(right, float):
                return self.wrap(left, right)
            raise Unsupported(type(node.op).__name__)
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
            if node.func.id == "cvt":
                return self.cvt(*[self.evaluate(a) for a in node.args])
            if node.func.id == "floatindex":
                return self.table(node)
            if node.func.id == "step":
                return Step(*[self.evaluate(a) for a in node.args])
        raise Unsupported(ast.dump(node)[:60])

    def scale(self, value, k):
        if isinstance(value, float):
            return value * k
        if isinstance(value, Linear):
            return Linear(value.name, value.a * k, value.b * k, value.period and value.period * abs(k))
        if isinstance(value, Sum):
            return Sum(value.constant * k,
                       [dict(i, curve=[[x, y * k] for x, y in i["curve"]]) for i in value.inputs])
        raise Unsupported("scaled step")

    def add(self, left, right):
        if isinstance(left, float) and isinstance(right, float):
            return left + right
        for value, k in ((left, right), (right, left)):
            if isinstance(value, Linear) and value.period is None and isinstance(k, float):
                return Linear(value.name, value.a, value.b + k)
        left, right = self.total(left), self.total(right)
        return Sum(left.constant + right.constant, left.inputs + right.inputs)

    def wrap(self, value, period):
        if value.period is None:
            if value.b != 0:
                raise Unsupported("shifted modulo")
            return Linear(value.name, value.a, 0.0, period)
        if abs(value.period / period - round(value.period / period)) > 1e-9:
            raise Unsupported("modulo of unrelated periods")
        return Linear(value.name, value.a, 0.0, period)

    def branch_points(self, step):
        """The curve points of a two-valued branch: its lower value, then its higher one past the threshold."""
        if not (isinstance(step.above, float) and isinstance(step.below, float)):
            raise Unsupported("branch of a compound value")
        at = (step.threshold - step.source.b) / step.source.a
        return step.source.name, [(at, step.below), (at + BRANCH_GAP, step.above)]

    def cvt(self, value, low, high, out_low, out_high):
        def clamp(v):
            return out_low + (out_high - out_low) * (min(max(v, low), high) - low) / (high - low)

        if isinstance(value, float):
            return clamp(value)
        if isinstance(value, Step):
            name, points = self.branch_points(value)
            return Sum(0.0, [self.input(name, [(x, clamp(y)) for x, y in points])])
        if not isinstance(value, Linear):
            raise Unsupported("cvt of a compound value")
        points = [((low - value.b) / value.a, out_low), ((high - value.b) / value.a, out_high)]
        repeat = value.period / abs(value.a) if value.period else 0.0
        return Sum(0.0, [self.input(value.name, points, repeat=repeat)])

    def table(self, node):
        """floatindex(cvt(x, low, high, 0, n), table): the table's entries spread over [low, high]."""
        inner, name = node.args
        if not (isinstance(inner, ast.Call) and getattr(inner.func, "id", "") == "cvt"
                and isinstance(name, ast.Name) and name.id in self.tables):
            raise Unsupported("floatindex")
        value, low, high, first, last = [self.evaluate(a) for a in inner.args]
        if not isinstance(value, Linear) or value.period or first != 0:
            raise Unsupported("floatindex argument")
        points = [((low + (high - low) * i / last - value.b) / value.a, y)
                  for i, y in enumerate(self.tables[name.id]) if i <= last]
        return Sum(0.0, [self.input(value.name, points)])

    def rewrite(self, text):
        for pattern, replacement in REWRITES:
            text = re.sub(pattern, replacement, text)
        return text

    def pressure(self, text):
        """The expression with each cvt input that is a pressure model replaced by a stand-in reading."""
        edits = []
        for call in re.finditer(r"\bcvt\(", text):
            spans = _call_arguments(text, call.end() - 1)
            if spans is None or any(begin <= call.start() < end for begin, end, _ in edits):
                continue
            begin, end = spans[0]
            found = il2_pressure.model(_normalize(text[begin:end]), self.pumps)
            if found is None:
                continue
            name = "pressure%d" % len(self.pressures)
            self.pressures[name] = found
            self.fields[name] = ("ModeledPressure", 0, 1.0, 0.0, 0)
            edits.append((begin, end, name))
        for begin, end, replacement in reversed(edits):
            text = text[:begin] + replacement + text[end:]
        return text

    def parse(self, text):
        text = self.rewrite(self.pressure(text))
        try:
            tree = ast.parse(text.strip(), mode="eval")
        except SyntaxError:
            raise Unsupported(text.strip()[:60]) from None
        value = self.total(self.evaluate(tree.body))
        # A roll mixed with another reading is a broken gauge's swing in IL-2, not the instrument.
        channels = {i["channel"] for i in value.inputs}
        if "RollAttitude" in channels and len(channels) > 1:
            raise Unsupported("roll mixed with another reading")
        return value


def _smoothing(sidecar):
    """Per-variable smoothing ticks from the class's own low-pass fields."""
    fields = (sidecar.get("class") or {}).get("fields") or []
    return {f["field"]: f["smoothing"]["oldWeight"] for f in fields if f.get("smoothing")}


def _constants(sidecar):
    """Class fields set only to a literal, by their value: states the pilot toggles in IL-2 (the sight's sun filter,
    dimPosition), which our game keeps at the class's initial value."""
    fields = (sidecar.get("class") or {}).get("fields") or []
    constants = {}
    for field in fields:
        if field.get("channels") or field.get("smoothing"):
            continue
        match = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)[fd]?\s*", field.get("raw") or "")
        if match:
            constants[field["field"]] = float(match.group(1))
    return constants


def _call_arguments(text, open_index):
    """The spans of a call's comma-separated arguments, whose opening '(' is at open_index; None when unbalanced."""
    spans, start, depth = [], open_index + 1, 0
    for position in range(open_index, len(text)):
        character = text[position]
        if character == "(":
            depth += 1
        elif character == ")":
            depth -= 1
            if depth == 0:
                spans.append((start, position))
                return spans
        elif character == "," and depth == 1:
            spans.append((start, position))
            start = position + 1
    return None


def _motion(parser, entry):
    """(turns, slides) of one chunkSetAngles or chunkSetLocate statement."""
    if entry["call"] == "chunkSetAngles":
        shifts, angles = [], sorted(((SLOTS.index(op["slot"]), op["raw"]) for op in entry["ops"]))
    else:
        if "xyz" not in entry:
            raise Unsupported("a chunkSetLocate the export kept no assignments of")
        shifts = sorted((int(i), raw) for i, raw in entry["xyz"].items())
        angles = sorted((int(i), raw) for i, raw in entry["ypr"].items())
    moved = []
    for axes, parts in ((SHIFT_AXES, shifts), ([AXES[s] for s in SLOTS], angles)):
        motions = []
        for slot, raw in parts:
            value = parser.parse(raw)
            if value.inputs or abs(value.constant) > 1e-9:
                motions.append({"axis": axes[slot], "offset": round(value.constant, 6), "inputs": value.inputs})
        moved.append(motions)
    return moved[1], moved[0]


def _field_reading(parser, record):
    """The VARIABLES-like tuple of a setNew field that is only a low-pass of one reading, else None.

    The class ticks such a field as old * old + source, divided or not; the same part of that update reaches our
    input with `old / (divisor - old)` ticks, exactly as (n * old + new) / (n + 1).
    """
    name = record.get("field") or ""
    smoothing = record.get("smoothing")
    if smoothing:
        if smoothing.get("sign") != "+":
            return None
        old, divisor, source = smoothing["oldWeight"], smoothing["divisor"], smoothing["input"]
    else:
        text = _normalize(record.get("raw") or "")
        divided = FILTER_DIVIDED.match(text)
        if divided:
            old, field = float(divided.group(1)), divided.group(2)
            source, divisor = divided.group(3), float(divided.group(4))
        else:
            plain = FILTER.match(text)
            if plain is None:
                return None
            old, field, source, divisor = float(plain.group(1)), plain.group(2), plain.group(3), 1.0
        if field != name:
            return None
    weight = divisor - old
    if weight <= 0.0:
        return None
    # Only one linear reading: noise, differences and branches are not one.
    try:
        tree = ast.parse(parser.rewrite(source).strip(), mode="eval")
        value = parser.evaluate(tree.body)
    except (SyntaxError, Unsupported):
        return None
    if not isinstance(value, Linear) or value.period is not None:
        return None
    channel, index, _, _, _ = parser.variable(value.name)
    return channel, index, value.a / weight, value.b / weight, old / weight


def _resolve_fields(parser, sidecar):
    """Binds the setNew fields that follow one reading, so rpm2, throttle1 or man1 reach their own input."""
    for record in (sidecar.get("class") or {}).get("fields") or []:
        name = record.get("field")
        if not name or name in VARIABLES or name in parser.fields:
            continue
        reading = _field_reading(parser, record)
        if reading is not None:
            parser.fields[name] = reading


def _signature(entry):
    """The statement with its engine indexes blanked, so its repeats per engine share one signature."""
    parts = [str(op.get("raw")) for op in entry.get("ops") or []]
    for key in ("xyz", "ypr"):
        parts.extend(str(value) for value in (entry.get(key) or {}).values())
    if entry.get("raw"):
        parts.append(str(entry["raw"]))
    return re.sub(r"engines\[\d+\]", "engines[#]", " ".join(parts))


def bindings(sidecar):
    """({node: {"turns", "slides"}}, skipped {node: reason})."""
    source = sidecar.get("class") or {}
    parser = Parser(source.get("tables") or {}, _smoothing(sidecar), _constants(sidecar), source.get("pumps"))
    _resolve_fields(parser, sidecar)
    variants = {}
    for entry in sidecar.get("instruments") or []:
        if entry.get("call") in ("chunkSetAngles", "chunkSetLocate"):
            variants.setdefault(entry["chunk"], []).append(entry)
    bound, skipped = {}, {}
    for node, entries in variants.items():
        # One statement written once per engine drives one gauge, so only its first engine is kept: a later engine
        # that becomes readable must not replace the binding the part already had.
        unique, seen = [], set()
        for entry in entries:
            signature = _signature(entry)
            if signature in seen:
                continue
            seen.add(signature)
            unique.append(entry)
        # A class may set a part in two branches (e.g. with and without radio navigation): the last one we can
        # express with an input wins. A pose from class constants only is the fallback.
        fixed = None
        for entry in reversed(unique):
            parser.read_constant = False
            try:
                turns, slides = _motion(parser, entry)
                found = {"turns": turns, "slides": slides}
                if not any(m["inputs"] for m in turns + slides):
                    if (turns or slides) and parser.read_constant and fixed is None:
                        fixed = found
                    raise Unsupported("no input")
                bound[node] = found
                skipped.pop(node, None)
                break
            except Unsupported as e:
                skipped[node] = str(e)
        if node not in bound and fixed is not None:
            bound[node] = fixed
            skipped.pop(node, None)
    return bound, skipped


def pressure_models(needles):
    """The cockpit's pressure models, taken out of the needles' inputs: equal ones are one entry, named after the first
    node that reads it, and each input names its entry."""
    models = []
    for needle in needles:
        for motion in needle["turns"] + needle["slides"]:
            for entry in motion["inputs"]:
                found = entry.pop("pressure", None)
                if found is None:
                    continue
                name = next((m["name"] for m in models if dict(m, name=None) == dict(found, name=None)), None)
                if name is None:
                    taken = {m["name"] for m in models}
                    name, count = needle["node"], 1
                    while name in taken:
                        count += 1
                        name = "%s_%d" % (needle["node"], count)
                    models.append(dict(found, name=name))
                entry["model"] = name
    return models


# A lamp is a switch: a comparison becomes the window of channel values it lights. IL-2 lights a leg's lamp from the
# position reached and from the leg still being there, which GearState holds together, reading a lost leg as -1.
LAMP_EPSILON = 0.001
BROKEN_LEG = -1.0
GEAR_LEG_INDEX = {"l": 0, "r": 1, "c": 2}
GEAR_ALL_INDEX = 3
# The main legs' lamps light on the position alone, whatever flag the class adds to the equality.
GEAR_AT_MAIN = re.compile(r"fm\.CT\.getGear([LR])\(\) == ([\d.]+)")
# The tail or nose leg's equality, with its own flag or without.
GEAR_AT_CENTRE = re.compile(r"\s*fm\.CT\.getGearC\(\) == ([\d.]+)( && fm\.Gears\.cgear)?\s*\Z")
# The position below a threshold only while the leg is still there; a lost leg reads -1 in GearState.
GEAR_ABOVE = re.compile(r"\s*fm\.CT\.getGear([LRC])\(\) > ([\d.]+) && fm\.Gears\.([lrc])gear\s*\Z")
GEAR_BELOW = re.compile(r"\s*fm\.CT\.getGear([LRC])\(\) < ([\d.]+) \|\| !fm\.Gears\.([lrc])gear\s*\Z")
GEAR_COMPARISON = re.compile(r"\s*fm\.CT\.getGear(?:([LRC]))?\(\) (==|>|<) ([\d.]+)\s*\Z")
FLAP_COMPARISON = re.compile(r"\s*fm\.CT\.getFlap\(\) (==|>|<) ([\d.]+)\s*\Z")
FLAP_BAND = re.compile(r"\s*fm\.CT\.getFlap\(\) > ([\d.]+) && fm\.CT\.getFlap\(\) < ([\d.]+)\s*\Z")


def _window(comparison, at):
    """The [min, max] a lamp comparison lights at."""
    if comparison == ">":
        return at + LAMP_EPSILON, EVER
    if comparison == "<":
        return -EVER, at - LAMP_EPSILON
    return at - LAMP_EPSILON, at + LAMP_EPSILON


def _lamp(text):
    match = re.search(r"fm\.EI\.engines\[(\d+)\]\.getControlMagnetos\(\) < ([\d.]+)", text)
    if match:
        return "MagnetoSwitch", int(match.group(1)), -EVER, float(match.group(2)) - LAMP_EPSILON
    match = GEAR_AT_MAIN.search(text)
    if match:
        at = float(match.group(2))
        index = GEAR_LEG_INDEX[match.group(1).lower()]
        return "GearPosition", index, at - LAMP_EPSILON, at + LAMP_EPSILON
    match = GEAR_AT_CENTRE.match(text)
    if match:
        at = float(match.group(1))
        channel = "GearState" if match.group(2) else "GearPosition"
        return channel, GEAR_LEG_INDEX["c"], at - LAMP_EPSILON, at + LAMP_EPSILON
    match = GEAR_ABOVE.match(text)
    if match and match.group(1).lower() == match.group(3).lower():
        at = float(match.group(2))
        # Above the threshold a present leg reads its own position, a lost one reads -1.
        if at >= BROKEN_LEG:
            return "GearState", GEAR_LEG_INDEX[match.group(1).lower()], at + LAMP_EPSILON, EVER
    match = GEAR_BELOW.match(text)
    if match and match.group(1).lower() == match.group(3).lower():
        at = float(match.group(2))
        if at > BROKEN_LEG:
            return "GearState", GEAR_LEG_INDEX[match.group(1).lower()], -EVER, at - LAMP_EPSILON
    match = GEAR_COMPARISON.match(text)
    if match:
        leg = (match.group(1) or "").lower()
        index = GEAR_LEG_INDEX[leg] if leg else GEAR_ALL_INDEX
        low, high = _window(match.group(2), float(match.group(3)))
        return "GearPosition", index, low, high
    match = FLAP_BAND.match(text)
    if match:
        low, high = float(match.group(1)), float(match.group(2))
        if low < high:
            return "FlapPosition", 0, low + LAMP_EPSILON, high - LAMP_EPSILON
    match = FLAP_COMPARISON.match(text)
    if match:
        low, high = _window(match.group(1), float(match.group(2)))
        return "FlapPosition", 0, low, high
    match = re.search(r"fm\.M\.fuel < ([\d.]+)", text)
    if match:
        return "Fuel", 0, -EVER, float(match.group(1)) - LAMP_EPSILON
    return None


# Share of the aircraft's health at which each IL-2 cockpit damage bit shows: our damage model has no cockpit hit
# locations, so the cockpit wears as the aircraft does. A spec switch overrides a node.
DAMAGE = {1: 0.75, 2: 0.35, 4: 0.6, 8: 0.6, 16: 0.55, 32: 0.55, 64: 0.45, 128: 0.5}


def switches(sidecar):
    """({node: switch} for lamps and damaged parts, {node: reason} skipped)."""
    found, skipped, damage = {}, {}, {}
    for entry in sidecar.get("instruments") or []:
        if entry.get("kind") != "visible":
            continue
        node = entry["chunk"]
        if entry.get("method") == "reflectWorldToInstruments":
            lamp = _lamp(re.sub(r"\b(\d+(?:\.\d+)?)f\b", r"\1", entry["raw"].replace("this.", "")))
            if lamp is None:
                skipped[node] = entry["raw"]
            else:
                channel, index, low, high = lamp
                previous = found.get(node)
                # A class may write one lamp twice, as a day and as a night variant; the position equality it already had
                # is the narrower reading of that leg, so a threshold lamp of the same leg does not replace it.
                if previous is not None and previous["channel"] == "GearPosition" and channel == "GearState":
                    continue
                found[node] = {"channel": channel, "index": index, "min": low, "max": high, "glow": 1.0}
        elif entry.get("method") == "reflectCockpitState" and entry.get("bit") in DAMAGE:
            # The first bit to be reached switches the node.
            at = DAMAGE[entry["bit"]]
            if node not in damage or at > damage[node][0]:
                damage[node] = (at, bool(entry["value"]))
    for node, (at, appears) in damage.items():
        found[node] = {"channel": "Health", "index": 0, "min": -EVER if appears else at + 0.0001,
                       "max": at if appears else EVER, "glow": 0.0}
    return found, skipped

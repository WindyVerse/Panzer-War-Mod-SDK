"""IL-2 cockpit code (sidecar `instruments`) -> our generic bindings.

A needle binding turns one node: [{axis, offset, inputs: [{channel, curve, extrapolate, repeat, smoothTime,
isAngle}]}]. A switch draws a node only while a channel is within [min, max]; lamps shine with their own colour.
Only here are IL-2 variable names, its chunk frame and its cockpit damage bits known; an expression the parser cannot
express is skipped and reported, never approximated.
"""
import ast
import math
import re

from .cockpit_description import EVER

# IL-2 chunk angles (yaw about +Z, pitch about -Y, roll about -X, applied roll first) in the imported node's local
# space, where a chunk vector (x, y, z) is (-y, -x, z).
AXES = {"yaw": [0.0, 0.0, -1.0], "pitch": [-1.0, 0.0, 0.0], "roll": [0.0, -1.0, 0.0]}
SLOTS = ("yaw", "pitch", "roll")
TICK = 0.03  # s per IL-2 cockpit update, for the (n * old + new) / (n + 1) smoothing

# name: (channel, index, scale, shift, default smoothing ticks) with value = scale * channel + shift
VARIABLES = {
    "altimeter": ("Altitude", 0, 1.0, 0.0, 0), "ias": ("Airspeed", 0, 1.0, 0.0, 0), "rpm": ("Rpm", 0, 1.0, 0.0, 0),
    "manifold": ("ManifoldPressure", 0, 1.0, 0.0, 0), "pictManifold": ("ManifoldPressure", 0, 1.0, 0.0, 3),
    "oil_in": ("OilTemperatureIn", 0, 1.0, 0.0, 0), "oil_out": ("OilTemperatureOut", 0, 1.0, 0.0, 0),
    "water_out": ("WaterTemperature", 0, 1.0, 0.0, 0), "fuel": ("Fuel", 0, 1.0, 0.0, 0),
    "blade": ("PropBladeAngle", 0, 1.0, 0.0, 0), "magneto": ("MagnetoSwitch", 0, 1.0, 0.0, 0),
    "compressor": ("CompressorStage", 0, 1.0, 0.0, 0), "throttle": ("ThrottleLever", 0, 1.0, 0.0, 10),
    "prop": ("PropLever", 0, 1.0, 0.0, 10), "mix": ("MixtureLever", 0, 1.0, 0.0, 8),
    # w.z: rad/s, nose left positive.
    "turn": ("YawRate", 0, -math.pi / 180.0, 0.0, 12),
    # Orientation.azimut(): the compass heading less 90 degrees.
    "azimuth": ("Heading", 0, 1.0, -90.0, 0), "vspeed": ("VerticalSpeed", 0, 1.0, 0.0, 199),
    "pictAiler": ("StickRoll", 0, 1.0, 0.0, 6), "pictElev": ("StickPitch", 0, 1.0, 0.0, 6),
    "rudder": ("Rudder", 0, 1.0, 0.0, 0), "brake_l": ("Brake", 0, 1.0, 0.0, 0),
    "brake_r": ("Brake", 1, 1.0, 0.0, 0), "tangage": ("PitchAttitude", 0, 1.0, 0.0, 0),
    "clock": ("ClockHours", 0, 1.0, 0.0, 0),
    # getBall: the slip ball, damped as IL-2 does (3.8e-4 per millisecond).
    "ball": ("SlipBall", 0, 1.0, 0.0, 87),
}
ENGINE = r"fm\.EI\.engines\[0\]\."
REWRITES = (
    (r"\(\(Cockpit\w+\)\s*Cockpit\w+\.this\)\.|Cockpit\w+\.this\.|\bthis\.|\((?:float|double)\)", ""),
    (r"(?<![\w.])(\d+(?:\.\d+)?(?:E-?\d+)?)[fd]\b", r"\1"),
    (r"interp\(setNew\.(\w+), setOld\.\1, f\)", r"\1"),
    (r"setNew\.(\w+)\.getDeg\([^()]*\)", r"\1"),
    (r"setNew\.(\w+)", r"\1"),
    (r"Pitot\.Indicator\(fm\.Loc\.z, fm\.getSpeedKMH\(\)\)", "ias"),
    (r"World\.getTimeofDay\(\)", "clock"), (r"getBall\([\d.]+\)", "ball"),
    (rf"Math\.toDegrees\({ENGINE}getPropPhi\(\) - {ENGINE}getPropPhiMin\(\)\)", "blade"),
    (ENGINE + r"getRPM\(\)", "rpm"), (ENGINE + r"getManifoldPressure\(\)", "manifold"),
    (ENGINE + "tOilIn", "oil_in"), (ENGINE + "tOilOut", "oil_out"), (ENGINE + "tWaterOut", "water_out"),
    (ENGINE + r"getControlMagnetos\(\)", "magneto"), (ENGINE + r"getControlCompressor\(\)", "compressor"),
    (r"fm\.M\.fuel", "fuel"), (r"fm\.CT\.getRudder\(\)", "rudder"), (r"fm\.CT\.getBrakeL\(\)", "brake_l"),
    (r"fm\.CT\.getBrakeR\(\)", "brake_r"), (r"fm\.Or\.getTangage\(\)", "tangage"), (r"\bw\.z\b", "turn"),
    (r"\b(\w+) > ([\d.]+) \? ([\d.]+) : ([\d.]+)", r"step(\1, \2, \3, \4)"),
)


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
    def __init__(self, tables, ticks, constants):
        self.tables, self.ticks, self.constants = tables, ticks, constants
        # Set when an expression read a class constant: its part then holds a fixed pose.
        self.read_constant = False

    def input(self, name, points, extrapolate=False, repeat=0.0):
        channel, index, _, _, ticks = VARIABLES[name]
        points = sorted([round(x, 9), round(y, 6)] for x, y in points)
        return {"channel": channel, "index": index, "curve": points, "extrapolate": extrapolate, "repeat": round(repeat, 12),
                "smoothTime": round(self.ticks.get(name, ticks) * TICK, 3), "isAngle": channel == "Heading"}

    def total(self, value):
        """Any value as degrees."""
        if isinstance(value, float):
            return Sum(value)
        if isinstance(value, Sum):
            return value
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
            if node.id not in VARIABLES:
                raise Unsupported(node.id)
            _, _, a, b, _ = VARIABLES[node.id]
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

    def cvt(self, value, low, high, out_low, out_high):
        def clamp(v):
            return out_low + (out_high - out_low) * (min(max(v, low), high) - low) / (high - low)

        if isinstance(value, float):
            return clamp(value)
        if isinstance(value, Step):
            source = value.source
            at = (value.threshold - source.b) / source.a
            return Sum(0.0, [self.input(source.name, [(at, clamp(value.below)), (at + 0.001, clamp(value.above))])])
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

    def parse(self, text):
        for pattern, replacement in REWRITES:
            text = re.sub(pattern, replacement, text)
        try:
            tree = ast.parse(text.strip(), mode="eval")
        except SyntaxError:
            raise Unsupported(text.strip()[:60]) from None
        return self.total(self.evaluate(tree.body))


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


def bindings(sidecar):
    """(bindings by node name, skipped {node: reason})."""
    parser = Parser((sidecar.get("class") or {}).get("tables") or {}, _smoothing(sidecar), _constants(sidecar))
    variants = {}
    for entry in sidecar.get("instruments") or []:
        if entry.get("call") == "chunkSetAngles":
            variants.setdefault(entry["chunk"], []).append(entry)
    bound, skipped = {}, {}
    for node, entries in variants.items():
        # A class may set a part in two branches (e.g. with and without radio navigation): the last one we can
        # express with an input wins. A pose from class constants only is the fallback.
        fixed = None
        for entry in reversed(entries):
            parser.read_constant = False
            try:
                turns = []
                for op in sorted(entry["ops"], key=lambda o: SLOTS.index(o["slot"])):
                    value = parser.parse(op["raw"])
                    if value.inputs or abs(value.constant) > 1e-9:
                        turns.append({"axis": AXES[op["slot"]], "offset": round(value.constant, 6),
                                      "inputs": value.inputs})
                if not any(t["inputs"] for t in turns):
                    if turns and parser.read_constant and fixed is None:
                        fixed = turns
                    raise Unsupported("no input")
                bound[node] = turns
                skipped.pop(node, None)
                break
            except Unsupported as e:
                skipped[node] = str(e)
        if node not in bound and fixed is not None:
            bound[node] = fixed
            skipped.pop(node, None)
    return bound, skipped


# Lamp conditions of the class code: (pattern, channel).
LAMPS = (
    (r"fm\.M\.fuel < ([\d.]+)", "Fuel"),
    (r"fm\.CT\.getGear([LR])\(\) == ([\d.]+)", "GearPosition"),
    (r"fm\.EI\.engines\[0\]\.getControlMagnetos\(\) < ([\d.]+)", "MagnetoSwitch"),
)
# Share of the aircraft's health at which each IL-2 cockpit damage bit shows: our damage model has no cockpit hit
# locations, so the cockpit wears as the aircraft does. A spec switch overrides a node.
DAMAGE = {1: 0.75, 2: 0.35, 4: 0.6, 8: 0.6, 16: 0.55, 32: 0.55, 64: 0.45, 128: 0.5}


def _lamp(text):
    for pattern, channel in LAMPS:
        match = re.search(pattern, text)
        if not match:
            continue
        if channel == "GearPosition":
            at = float(match.group(2))
            return channel, "LR".index(match.group(1)), at - 0.001, at + 0.001
        return channel, 0, -EVER, float(match.group(1)) - 0.001
    return None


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

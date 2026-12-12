"""A pressure gauge's reading as one of our cockpit pressure models:

    offset + temperature curve x rpm curve x readiness ^ power

The rpm curve is always over a pump pressure field (rpmGeneratedPressure), so it reads the pump's built-up pressure
(rpmThroughPump, channel PumpRpm), not the present engine speed. The numbers stay in the units the class draws its dial
with. A reading with neither readiness nor a pump needs no model (it is linear in one input); a reading that does not
fit the form is left to the parser, which skips it.
"""
import ast
import re

ENGINE = r"fm\.EI\.engines\[(\d+)\]\."
TEMPERATURE = re.compile(ENGINE + r"tOil(In|Out)\b")
READINESS = re.compile(ENGINE + r"getReadyness\(\)")
SIDES = {"In": "Inlet", "Out": "Outlet"}
PUMP_SOURCE = re.compile(r"rpmGeneratedPressure\d*(?:\[(\d+)\])?\Z")
NUMBER = r"-?\d+(?:\.\d+)?"
# Points a linear temperature term is written with; the curve continues past them.
LINEAR_SPAN = 100.0
# Samples a branch is compared with its curve at, to prove the curve says the same.
SAMPLES = 400
TOLERANCE = 1e-6


class Mismatch(Exception):
    pass


def _closing(text, open_index):
    depth = 0
    for position in range(open_index, len(text)):
        depth += {"(": 1, ")": -1}.get(text[position], 0)
        if depth == 0:
            return position
    raise Mismatch("unbalanced")


def _strip(text):
    """Without surrounding spaces and parentheses that wrap the whole text."""
    text = text.strip()
    while text.startswith("(") and _closing(text, 0) == len(text) - 1:
        text = text[1:-1].strip()
    return text


def _cvt(x, low, high, out_low, out_high):
    return out_low + (out_high - out_low) * (min(max(x, low), high) - low) / (high - low)


def _split_branch(text):
    """(condition, then, else) of a Java ternary, else None."""
    depth, question, nested = 0, None, 0
    for position, character in enumerate(text):
        depth += {"(": 1, ")": -1}.get(character, 0)
        if depth:
            continue
        if character == "?":
            if question is None:
                question = position
            else:
                nested += 1
        elif character == ":":
            if nested:
                nested -= 1
            elif question is not None:
                return text[:question], text[question + 1:position], text[position + 1:]
    return None


def _branches(text, name, segments, thresholds):
    """A function of x for nested `name < k ? cvt(name, ..) : ..`; collects its segments and thresholds."""
    text = _strip(text)
    split = _split_branch(text)
    if split is not None:
        condition = re.fullmatch(rf"\s*{re.escape(name)}\s*([<>])\s*({NUMBER})\s*", split[0])
        if condition is None:
            raise Mismatch("branch condition")
        above, at = condition.group(1) == ">", float(condition.group(2))
        thresholds.append(at)
        then, other = (_branches(part, name, segments, thresholds) for part in split[1:])
        return lambda x: then(x) if (x > at if above else x < at) else other(x)
    call = re.fullmatch(rf"cvt\(\s*{re.escape(name)}\s*,\s*({NUMBER})\s*,\s*({NUMBER})\s*,\s*({NUMBER})\s*,"
                        rf"\s*({NUMBER})\s*\)", text)
    if call is None:
        raise Mismatch("branch value")
    segment = tuple(float(v) for v in call.groups())
    segments.append(segment)
    return lambda x: _cvt(x, *segment)


def piecewise(text, name):
    """The clamped curve [(x, y)] that equals a branch of cvt calls over one variable."""
    segments, thresholds = [], []
    function = _branches(text, name, segments, thresholds)
    segments.sort()
    points = [(segments[0][0], segments[0][2])]
    for low, high, out_low, out_high in segments:
        if low >= high or abs(low - points[-1][0]) > TOLERANCE or abs(out_low - points[-1][1]) > TOLERANCE:
            raise Mismatch("segments do not join")
        points.append((high, out_high))
    first, last = points[0][0], points[-1][0]
    for step in range(SAMPLES + 1):
        x = first - 10.0 + (last - first + 20.0) * step / SAMPLES
        if all(abs(x - at) > TOLERANCE for at in thresholds):
            expected = next((_cvt(x, *s) for s in segments if x <= s[1]), points[-1][1])
            if abs(function(x) - expected) > TOLERANCE:
                raise Mismatch("branch differs from its segments")
    return points


def pump_curve(raw):
    """The rpm curve of a class's pump pressure field: a branch of cvt calls over its engine-speed field."""
    source = re.search(r"cvt\(\s*(\w+(?:\[\d+\])?)", raw)
    if source is None or PUMP_SOURCE.match(source.group(1)) is None:
        raise Mismatch("not an engine speed")
    return piecewise(raw, source.group(1))


def _pump_engine(raw):
    """The engine index of a per-engine pump field (`rpmGeneratedPressure[n]`), else None."""
    match = PUMP_SOURCE.match(re.search(r"cvt\(\s*(\w+(?:\[\d+\])?)", raw).group(1))
    return int(match.group(1)) if match and match.group(1) is not None else None


def _linear_points(slope, constant):
    return [(0.0, constant), (LINEAR_SPAN, constant + slope * LINEAR_SPAN)]


def _maximum_points(floor, slope):
    """max(floor, slope * t): flat up to the knee, then the line."""
    if slope <= 0.0:
        raise Mismatch("falling maximum")
    knee = floor / slope
    return [(knee - LINEAR_SPAN, floor), (knee, floor), (knee + LINEAR_SPAN, floor + slope * LINEAR_SPAN)]


def _number(node):
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
        return float(node.value)
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
        value = _number(node.operand)
        return None if value is None else -value
    return None


def _linear(node):
    """(slope, constant) of an expression linear in T, else None."""
    value = _number(node)
    if value is not None:
        return 0.0, value
    if isinstance(node, ast.Name):
        return (1.0, 0.0) if node.id == "T" else None
    if not isinstance(node, ast.BinOp):
        return None
    left, right = _linear(node.left), _linear(node.right)
    if left is None or right is None:
        return None
    if isinstance(node.op, ast.Add):
        return left[0] + right[0], left[1] + right[1]
    if isinstance(node.op, ast.Sub):
        return left[0] - right[0], left[1] - right[1]
    if isinstance(node.op, ast.Mult) and (left[0] == 0.0 or right[0] == 0.0):
        return left[0] * right[1] + right[0] * left[1], left[1] * right[1]
    return None


def _factors(node):
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mult):
        return _factors(node.left) + _factors(node.right)
    return [node]


def _product(node, curves):
    """(scale, temperature (points, extrapolate) or None, rpm points or None, readiness power)."""
    scale, temperature, rpm, power = 1.0, None, None, 0
    for factor in _factors(node):
        value = _number(factor)
        name = factor.id if isinstance(factor, ast.Name) else None
        if value is not None:
            scale *= value
        elif name == "R":
            power += 1
        elif name in curves:
            kind, points = curves[name]
            if kind == "rpm":
                if rpm is not None:
                    raise Mismatch("two pumps")
                rpm = points
            else:
                if temperature is not None:
                    raise Mismatch("two temperature terms")
                temperature = points, kind == "maximum"
        else:
            linear = _linear(factor)
            if linear is None or linear[0] == 0.0 or temperature is not None:
                raise Mismatch("factor")
            temperature = _linear_points(*linear), True
    return scale, temperature, rpm, power


def model(expression, pumps):
    """The pressure model of an expression (casts and number suffixes already removed), or None."""
    engines, sides, curves, pump_engines = set(), set(), {}, set()

    def temperature(match):
        engines.add(int(match.group(1)))
        sides.add(SIDES[match.group(2)])
        return "T"

    def readiness(match):
        engines.add(int(match.group(1)))
        return "R"

    text = READINESS.sub(readiness, TEMPERATURE.sub(temperature, expression))
    try:
        for name, raw in (pumps or {}).items():
            # The whole name: `oilPressure` is not the start of a per-engine `oilPressure[0]`.
            spelled = rf"(?<!\w){re.escape(name)}(?![\w\[])"
            if re.search(spelled, text):
                key = f"P{len(curves)}"
                curves[key] = "rpm", pump_curve(raw)
                pump_engines.add(_pump_engine(raw))
                text = re.sub(spelled, key, text)
        if not re.search(r"\bR\b", text) and not curves:
            return None
        # A branch of cvt calls over the oil temperature is one temperature curve.
        position = 0
        while position < len(text):
            if text[position] == "(" and not text[:position].endswith(("cvt", "max")):
                end = _closing(text, position)
                inner = _strip(text[position:end + 1])
                if _split_branch(inner) is not None:
                    key = f"C{len(curves)}"
                    curves[key] = "curve", piecewise(inner, "T")
                    text = text[:position] + key + text[end + 1:]
            position += 1
        maximum = re.search(rf"Math\.max\(\s*({NUMBER})\s*,\s*T\s*\*\s*({NUMBER})\s*\)", text)
        if maximum is not None:
            key = f"C{len(curves)}"
            curves[key] = "maximum", _maximum_points(float(maximum.group(1)), float(maximum.group(2)))
            text = text[:maximum.start()] + key + text[maximum.end():]
        node = ast.parse(_strip(text), mode="eval").body
        offset = 0.0
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
            if _number(node.left) is not None:
                offset, node = _number(node.left), node.right
            elif _number(node.right) is not None:
                offset, node = _number(node.right), node.left
        scale, heat, rpm, power = _product(node, curves)
    except (Mismatch, SyntaxError):
        return None
    if len(engines) != 1 or len(sides) > 1 or power > 2:
        return None
    # A pump array read for another engine than the gauge's own.
    if pump_engines - {None, *engines}:
        return None
    # The scale goes into whichever curve there is.
    if heat is not None:
        heat = [(x, y * scale) for x, y in heat[0]], heat[1]
    elif rpm is not None:
        rpm = [(x, y * scale) for x, y in rpm]
    elif scale != 1.0:
        return None

    def rounded(points):
        return [[round(x, 6), round(y, 6)] for x, y in points]

    return {"engine": engines.pop(), "offset": round(offset, 6), "oilTemperature": sides.pop() if sides else "Inlet",
            "temperatureCurve": rounded(heat[0]) if heat else [], "extrapolateTemperature": bool(heat and heat[1]),
            "rpmCurve": rounded(rpm) if rpm else [], "rpmThroughPump": bool(rpm), "readinessPower": power}

"""IL-2 cockpit conditions -> clause sets on our channels.

A condition (an `if` guard, a `chunkVisible` argument, a ternary's test) becomes a disjunction of terms, each term a
list of clauses {channel, index, min, max} that all hold. Negation follows De Morgan with each clause's complement, and
clauses on the same channel within a term intersect. In the description a clause list is flat: a clause with "or"
starts the next term (CockpitClause.startsGroup).
"""
import ast
import math
import re

from .cockpit_description import EVER

TRUE = [[]]
FALSE = []
# A comparison's window edge: x > a lights from a + EPSILON (il2_instruments.LAMP_EPSILON).
EPSILON = 0.001
# The gap left between a window and its complement.
GAP = 1e-6
MAX_TERMS = 24
ON = 0.5
# A leg reads -1 in GearState once it is lost (il2_instruments.BROKEN_LEG).
LEG_PRESENT = -0.5
GEAR_LEG_INDEX = {"l": 0, "r": 1, "c": 2}

# Class state that is one of our channels: CockpitB24D's release lamp timer runs 4 s from the bomb trigger.
READINGS = (
    (re.compile(r"\(?\s*bombReleaseTimer < 4000\.0 && bombReleaseTimer > 0\.0\s*\)?"), "release_light"),
)
# Boolean readings: pattern -> (channel, index or the group that holds it, min, max) while true.
BOOLEANS = (
    (re.compile(r"release_light\Z"), ("ReleaseLight", 0, ON, EVER)),
    (re.compile(r"fm\.AS\.externalStoresDropped\Z"), ("StoresDropped", 0, ON, EVER)),
    (re.compile(r"fm\.AS\.bLandingLightOn\Z"), ("LandingLight", 0, ON, EVER)),
    (re.compile(r"fm\.AS\.bNavLightsOn\Z"), ("NavLights", 0, ON, EVER)),
    (re.compile(r"cockpitLightControl\Z"), ("CockpitLights", 0, ON, EVER)),
    (re.compile(r"fm\.Gears\.bIsHydroOperable\Z"), ("HydraulicPressure", 0, ON, EVER)),
    (re.compile(r"fm\.CT\.(?:save)?WeaponControl\[(\d+)\]\Z"), ("Trigger", 1, ON, EVER)),
    (re.compile(r"fm\.Gears\.([lrc])gear\Z"), ("GearState", "leg", LEG_PRESENT, EVER)),
    # A bomb aimer class's bEntered: the head is on the bombsight, which is the only way our bomb aimer view is open.
    (re.compile(r"bEntered\Z"), ("BombsightView", 0, ON, EVER)),
)
# Equipment of a cockpit class we do not model reads false: CockpitHE_111H6_Bombardier's torpedo sight (hasToKG).
ABSENT_EQUIPMENT = re.compile(r"hasToKG\Z")
# A gun's hook (gun[k], CockpitBF_110C4B) read through its weapon entry: rounds, refilling and a shot this frame.
GUN = r"(\w+)\[(\d+)\]"
HAVE_BULLETS = re.compile(GUN + r"\.haveBullets\(\)\Z")
NULL_CHECK = re.compile(r"(\w+(?:\[\d+\])?) (==|!=) null\Z")
RELOADING = re.compile(GUN + r"\.remainingReloadTime\(\) (<=|<|>|>=) (-?[\d.]+)L?\Z")
SHOT = (re.compile(GUN + r"\.countBullets\(\) != (\w+)\Z"), re.compile(r"(\w+) != " + GUN + r"\.countBullets\(\)\Z"))
ROUNDS = re.compile(GUN + r"\.countBullets\(\)")
# Damage flags of a cockpit class (dialsR1Dmg, bGunsightDmg): the instrument is whole, so they read false.
DAMAGE_FLAG = re.compile(r"\w*(?:Dmg|Damage|Damaged)\w*\Z")
# fm.isTick(n, k): the class updates the part every n ticks only; the reading itself holds.
THROTTLE = re.compile(r"fm\.isTick\(\d+, \d+\)\Z")
# Fm.Gears.isAnyDamaged(): no leg is damaged short of being lost (GearState reads the loss).
GEAR_DAMAGED = re.compile(r"fm\.Gears\.isAnyDamaged\(\)\Z")
# A cockpit damage bit (astateCockpitState & 8): the panel is whole, as with DAMAGE_FLAG.
COCKPIT_DAMAGE = re.compile(r"\(\s*fm\.AS\.astateCockpitState & \d+\s*\) (==|!=) 0\Z")
COMPARISON = re.compile(r"(.+?)\s*(<=|>=|==|!=|<|>)\s*(.+)\Z")
NUMBER = re.compile(r"-?\d+(?:\.\d+)?(?:E-?\d+)?\Z")


class Unsupported(Exception):
    pass


def normalize(text):
    text = re.sub(r"\(\(Cockpit\w+\)\s*Cockpit\w+\.this\)\.|Cockpit\w+\.this\.|\bthis\.|\((?:float|double|int)\)", "",
                  text)
    text = re.sub(r"(?<![\w.])(\d+(?:\.\d+)?(?:E-?\d+)?)[fdL]\b", r"\1", text)
    for pattern, replacement in READINGS:
        text = pattern.sub(replacement, text)
    return text.strip()


def _wrapped(text):
    """True when the whole text sits in one pair of parentheses."""
    if not (text.startswith("(") and text.endswith(")")):
        return False
    depth = 0
    for i, c in enumerate(text):
        depth += c == "("
        depth -= c == ")"
        if depth == 0 and i < len(text) - 1:
            return False
    return True


def _split(text, operator):
    parts, depth, start, i = [], 0, 0, 0
    while i < len(text):
        c = text[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif depth == 0 and text.startswith(operator, i):
            parts.append(text[start:i].strip())
            i += len(operator)
            start = i
            continue
        i += 1
    parts.append(text[start:].strip())
    return parts


def ternary(text):
    """(test, when true, when false) of a top-level `a ? b : c`, else None."""
    text = text.strip()
    while _wrapped(text):
        inner = text[1:-1].strip()
        if "?" not in inner:
            break
        text = inner
    depth, question = 0, None
    for i, c in enumerate(text):
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif c == "?" and depth == 0 and question is None:
            question = i
        elif c == ":" and depth == 0 and question is not None:
            # The matching ':' of the first '?': nested ternaries in the true branch are parenthesised by CFR.
            if text[question + 1:i].count("?") == text[question + 1:i].count(":"):
                return text[:question].strip(), text[question + 1:i].strip(), text[i + 1:].strip()
    return None


def tree(text):
    """('or' | 'and', [..]), ('not', x) or ('atom', text) of a Java condition."""
    text = text.strip()
    while _wrapped(text):
        text = text[1:-1].strip()
    parts = _split(text, "||")
    if len(parts) > 1:
        return ("or", [tree(p) for p in parts])
    parts = _split(text, "&&")
    if len(parts) > 1:
        return ("and", [tree(p) for p in parts])
    if text.startswith("!") and not text.startswith("!="):
        return ("not", tree(text[1:]))
    return ("atom", text)


def _intersect(term, clause):
    """The term with one more clause, or None when they cannot hold together."""
    out = []
    merged = False
    for c in term:
        if (c["channel"], c["index"]) == (clause["channel"], clause["index"]):
            low, high = max(c["min"], clause["min"]), min(c["max"], clause["max"])
            if low > high:
                return None
            out.append(dict(c, min=low, max=high))
            merged = True
        else:
            out.append(c)
    if not merged:
        out.append(dict(clause))
    return out


def conjoin(left, right):
    out = []
    for a in left:
        for b in right:
            term = list(a)
            for clause in b:
                term = _intersect(term, clause)
                if term is None:
                    break
            if term is not None:
                out.append(term)
    return simplify(out)


def disjoin(left, right):
    return simplify(left + right)


def _implies(term, other):
    """True when term holding means other holds (other's clauses all contain one of term's)."""
    for clause in other:
        found = next((c for c in term if (c["channel"], c["index"]) == (clause["channel"], clause["index"])), None)
        if found is None or found["min"] < clause["min"] or found["max"] > clause["max"]:
            return False
    return True


def simplify(terms):
    kept = []
    for i, term in enumerate(terms):
        if any(_implies(term, other) and (not _implies(other, term) or j < i)
               for j, other in enumerate(terms) if j != i):
            continue
        kept.append(term)
    if len(kept) > MAX_TERMS:
        raise Unsupported("a condition with too many cases")
    return kept


def _complement(clause):
    out = []
    if clause["min"] > -EVER:
        out.append([dict(clause, min=-EVER, max=clause["min"] - GAP)])
    if clause["max"] < EVER:
        out.append([dict(clause, min=clause["max"] + GAP, max=EVER)])
    return out


def negate(terms):
    result = TRUE
    for term in terms:
        either = FALSE
        for clause in term:
            either = disjoin(either, _complement(clause))
        result = conjoin(result, either)
    return result


def clause(channel, index, low, high):
    return {"channel": channel, "index": index, "min": low, "max": high}


def _window(operator, at):
    if operator == ">":
        return at + EPSILON, EVER
    if operator == ">=":
        return at - EPSILON, EVER
    if operator == "<":
        return -EVER, at - EPSILON
    if operator == "<=":
        return -EVER, at + EPSILON
    return at - EPSILON, at + EPSILON


FLIP = {">": "<", "<": ">", ">=": "<=", "<=": ">=", "==": "==", "!=": "!="}


class Conditions:
    """Turns conditions into clause sets. reading(text) gives (channel, index, scale, shift) of a linear reading or
    raises; guns maps a gun hook array element (`gun[4]`) to its weapon entry."""

    def __init__(self, reading, guns=None, toggles=()):
        self.reading, self.guns, self.toggles = reading, guns or {}, set(toggles)

    def of(self, text):
        return self._terms(tree(normalize(text)), False)

    def _terms(self, node, negated):
        kind = node[0]
        if kind == "not":
            return self._terms(node[1], not negated)
        if kind in ("and", "or"):
            joins_all = (kind == "and") != negated
            result = TRUE if joins_all else FALSE
            for part in node[1]:
                terms = self._terms(part, negated)
                result = conjoin(result, terms) if joins_all else disjoin(result, terms)
            return result
        terms = self.atom(node[1])
        return negate(terms) if negated else terms

    def entry(self, array, index):
        key = "%s[%s]" % (array, index)
        if key not in self.guns:
            raise Unsupported("%s has no weapon entry" % key)
        return self.guns[key]

    def atom(self, text):
        text = text.strip()
        if text == "true":
            return TRUE
        if text == "false":
            return FALSE
        if text in self.toggles:
            return [[clause("Flicker", 0, ON, EVER)]]
        if DAMAGE_FLAG.match(text) or ABSENT_EQUIPMENT.match(text):
            return FALSE
        if GEAR_DAMAGED.match(text):
            return FALSE
        if THROTTLE.match(text):
            return TRUE
        m = COCKPIT_DAMAGE.match(text)
        if m:
            return TRUE if m.group(1) == "==" else FALSE
        for pattern, (channel, index, low, high) in BOOLEANS:
            m = pattern.match(text)
            if m:
                if index == "leg":
                    index = GEAR_LEG_INDEX[m.group(1)]
                elif index == 1:
                    index = int(m.group(1))
                return [[clause(channel, index, low, high)]]
        m = HAVE_BULLETS.match(text)
        if m:
            return [[clause("WeaponRounds", self.entry(m.group(1), m.group(2)), ON, EVER)]]
        m = NULL_CHECK.match(text)
        if m:
            return FALSE if m.group(2) == "==" else TRUE
        m = RELOADING.match(text)
        if m:
            # remainingReloadTime() is -1 while the gun is not reloading.
            idle = eval_comparison(-1.0, m.group(3), float(m.group(4)))
            reloading = eval_comparison(1.0, m.group(3), float(m.group(4)))
            if idle == reloading:
                return TRUE if idle else FALSE
            entry = self.entry(m.group(1), m.group(2))
            return [[clause("WeaponRefilling", entry, -EVER, ON) if idle else clause("WeaponRefilling", entry, ON, EVER)]]
        for pattern in SHOT:
            m = pattern.match(text)
            if m:
                array, index = (m.group(1), m.group(2)) if pattern is SHOT[0] else (m.group(2), m.group(3))
                return [[clause("WeaponShot", self.entry(array, index), ON, EVER)]]
        m = COMPARISON.match(text)
        if m is None:
            raise Unsupported(text[:60])
        left, operator, right = m.group(1).strip(), m.group(2), m.group(3).strip()
        if NUMBER.match(left) and NUMBER.match(right):
            return TRUE if eval_comparison(float(left), operator, float(right)) else FALSE
        if NUMBER.match(left):
            left, right, operator = right, left, FLIP[operator]
        if not NUMBER.match(right):
            raise Unsupported(text[:60])
        left = ROUNDS.sub(lambda g: "weapon_rounds_e%d" % self.entry(g.group(1), g.group(2)), left)
        channel, index, scale, shift = self.reading(left)
        at = (float(right) - shift) / scale
        if scale < 0:
            operator = FLIP[operator]
        if operator == "!=":
            return negate([[clause(channel, index, *_window("==", at))]])
        return [[clause(channel, index, *_window(operator, at))]]


def eval_comparison(left, operator, right):
    return {"<": left < right, "<=": left <= right, ">": left > right, ">=": left >= right,
            "==": left == right, "!=": left != right}[operator]


def flat(terms):
    """The description's clause list: a clause with "or" starts the next term."""
    out = []
    for t, term in enumerate(terms):
        for c, item in enumerate(term):
            out.append(dict(item, **{"or": t > 0 and c == 0}))
    return out


def gate(motion, terms):
    """The motion with a gate, none when the terms always hold."""
    if terms == TRUE:
        return motion
    return dict(motion, gate=flat(terms))


# --- the texture scroll a class computes for a material (CockpitBF_110C4B's drum counters) ---

def java_expression(text):
    """A Java expression of the counter arithmetic as Python: ternaries become conditionals."""
    text = normalize(text)
    found = ternary(text)
    if found is not None:
        test, yes, no = found
        return "((%s) if (%s) else (%s))" % (java_expression(yes), java_expression(test), java_expression(no))
    text = text.replace("&&", " and ").replace("||", " or ")
    return re.sub(r"!(?!=)", " not ", text)


def _cvt(value, low, high, out_low, out_high):
    if high == low:
        return out_low
    value = min(max(value, low), high)
    return out_low + (out_high - out_low) * (value - low) / (high - low)


def run(statements, value, rounds_pattern, rounds):
    """The value the statements leave for a gun holding `rounds`."""
    env = {"cvt": _cvt, "__builtins__": {}}

    def evaluate(expression):
        expression = rounds_pattern.sub(str(rounds), java_expression(expression))
        return float(eval(compile(ast.parse(expression, mode="eval"), "<counter>", "eval"), env))

    for statement in statements:
        statement = normalize(statement)
        loop = re.match(r"while\s*\((.+?)\)\s*\{(.*)\}\Z", statement, re.S)
        if loop:
            for _ in range(10000):
                if not evaluate(loop.group(1)):
                    break
                run_simple(loop.group(2).strip(), env, evaluate)
            continue
        run_simple(statement, env, evaluate)
    return evaluate(value)


def run_simple(statement, env, evaluate):
    for part in [s for s in statement.split(";") if s.strip()]:
        m = re.match(r"\s*(\w+)\s*([-+*/]?=)\s*(.+)\Z", part, re.S)
        if m is None:
            if re.match(r"\s*\w+\.setLayer\(\d+\)\s*\Z", part):
                continue
            raise Unsupported(part.strip()[:60])
        name, operator, expression = m.group(1), m.group(2), m.group(3)
        value = evaluate(expression)
        if operator == "=":
            env[name] = value
        else:
            env[name] = {"+=": env[name] + value, "-=": env[name] - value, "*=": env[name] * value,
                         "/=": env[name] / value}[operator]


def staircase(values):
    """Curve points of a counter read at whole rounds 0..n: a step half a round before each change."""
    points = [[0.0, values[0]]]
    for k in range(1, len(values)):
        if abs(values[k] - values[k - 1]) > 1e-9:
            points.append([k - 0.5 - 1e-3, values[k - 1]])
            points.append([k - 0.5, values[k]])
    points.append([float(len(values) - 1), values[-1]])
    return [[round(x, 6), round(y, 6)] for x, y in points]


def wrap(value):
    """A texture offset folded into one tile, [0, 1)."""
    return value - math.floor(value + 1e-9)

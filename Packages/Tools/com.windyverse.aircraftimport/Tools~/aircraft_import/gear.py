"""Landing gear: the hinge axes that bring each wheel to its hook, and the dynamics prefab's landing gear data.

The tree is left with the gear down, so hit boxes, thumbnails and edit-mode views show the aircraft as it stands."""
import itertools
import math

from . import mathx
from .fields import Array
from .spec import SpecError
from .tree import find

AXIS_NAMES = ["x", "-x", "y", "-y", "z", "-z"]
AXES = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
FIT_TOLERANCE = 0.01
# EGearLeg and EGearEase
LEGS = {"L": "Left", "R": "Right", "C": "Centre"}
EASES = {"linear": "Linear", "cosine": "Cosine"}
SECONDS = 5.0
# Distance from the tyre's centre to the rotation axis before visible wobble (m).
PIVOT_TOLERANCE = 0.005
# A tyre may stand this far above the rest ground (m); it is drawn touching, the strut never longer than the model's.
FLOAT_TOLERANCE = 0.005
# Below this cosine a strut axis is not one the tyre rises along.
MIN_STRUT_COSINE = 0.5


def axis_of(node, direction):
    """(axis, cosine): the node's own axis nearest a root-space direction, as it is posed."""
    rotation = mathx.world_rotation(node)
    best, best_dot = AXES[0], -1.0
    for axis in AXES:
        value = mathx.dot(mathx.rotate(rotation, axis), direction)
        # Mirrored axes can tie exactly; rounding noise must not pick the later one.
        if value > best_dot + 1e-6:
            best, best_dot = axis, value
    return best, best_dot


def wheel_names(spec):
    return [w for leg in (spec.data.get("gear") or {}).get("legs") or [] for w in leg.get("wheels") or []]


def _unit(v):
    length = math.sqrt(mathx.dot(v, v))
    return [c / length for c in v]


def rest_normal(spec):
    """The rest ground's normal in the model root's space: the plane through the three deployed hooks."""
    hooks = {leg["leg"]: spec.body(leg["deployed"]) for leg in spec.data["gear"]["legs"]}
    if set(hooks) != set(LEGS):
        return [0, 1, 0]
    normal = _unit(mathx.cross(mathx.sub(hooks["R"], hooks["L"]), mathx.sub(hooks["C"], hooks["L"])))
    return normal if normal[1] > 0 else [-c for c in normal]


def _end_angle(chunk):
    """Doors can close again and links can turn back before full extension. Match LandingGearJoint.Share(1)."""
    ease = chunk.get("ease")
    return chunk["angle"] * ease[-1] if isinstance(ease, list) else chunk["angle"]


def _search(leg, chunks, wheel, hook_local, target):
    """Every combination of the free chunks' axes, first chunk outermost; ties keep the first."""
    free = [i for i, c in enumerate(leg["chunks"]) if c.get("axis") is None]
    axes = [None if c.get("axis") is None else AXES[AXIS_NAMES.index(c["axis"])] for c in leg["chunks"]]
    bases = [n.rotation for n in chunks]
    best, best_axes = float("inf"), None
    for combo in itertools.product(range(len(AXES)), repeat=len(free)):
        for i, a in zip(free, combo):
            axes[i] = AXES[a]
        for node, base, chunk, axis in zip(chunks, bases, leg["chunks"], axes):
            node.rotation = mathx.multiply(base, mathx.angle_axis(_end_angle(chunk), axis))
        error = mathx.distance(mathx.to_root(wheel, hook_local), target)
        # Mirrored axes can tie exactly; rounding noise must not pick the later one.
        if error < best - 1e-6:
            best, best_axes = error, list(axes)
    for node, base in zip(chunks, bases):
        node.rotation = base
    return best, best_axes, bases


def _joints(spec, leg, chunks, carrier, rest_up, report):
    """Turns the leg's chunks down and returns their joints."""
    rest_hook = spec.body(leg["retracted" if rest_up else "deployed"])
    hook_local = mathx.from_root(carrier, rest_hook)
    target = spec.body(leg["deployed" if rest_up else "retracted"])
    error, axes, bases = _search(leg, chunks, carrier, hook_local, target)
    rest_error = mathx.distance(mathx.to_root(carrier, hook_local), rest_hook)
    names = " ".join(AXIS_NAMES[AXES.index(a)] for a in axes)
    moved_name, rest_name = ("deployed", "retracted") if rest_up else ("retracted", "deployed")
    report.append(f"gear {leg['leg']}: {moved_name} hook error {error:.3f} m, axes {names}, "
                  f"{rest_name} {rest_error:.4f}")
    if error > FIT_TOLERANCE:
        report.append(f"WARN gear {leg['leg']}: hook misses by {error:.3f} m: check the chunks, angles and hooks")

    joints = []
    for node, base, chunk, axis in zip(chunks, bases, leg["chunks"], axes):
        angle = chunk["angle"]
        moved = mathx.multiply(base, mathx.angle_axis(_end_angle(chunk), axis))
        window = chunk.get("window") or leg.get("window") or [0, 1]
        ease = chunk.get("ease") or leg.get("ease", "linear")
        joints.append({"node": node, "retracted": base if rest_up else moved, "axis": axis,
                       "angle": angle if rest_up else -angle,
                       "ease": "Sampled" if isinstance(ease, list) else EASES[ease],
                       "start": window[0], "end": window[1]})
        if isinstance(ease, list):
            joints[-1]["samples"] = Array(ease)
        node.rotation = moved if rest_up else base
        report.append(f"  {node.path}")
    return joints


def _wheel(label, node, report):
    """The wheel's own axle and its tyre, measured on the mesh with the gear down."""
    vertices = node.mesh.get("vertices") if node.mesh else None
    if not vertices:
        raise SpecError(f"{label}: {node.name} has no mesh in the inspection; run inspect-args again")
    points = [mathx.to_root(node, v) for v in vertices]
    rotation = mathx.world_rotation(node)

    def extent(axis):
        along = [mathx.dot(p, axis) for p in points]
        return min(along), max(along)

    directions = {name: mathx.rotate(rotation, AXES[AXIS_NAMES.index(name)]) for name in ("x", "y", "z")}
    spans = {name: extent(d) for name, d in directions.items()}
    thin = min(spans, key=lambda name: spans[name][1] - spans[name][0])
    axle = directions[thin]
    local = AXES[AXIS_NAMES.index(thin)]
    if axle[0] < 0:
        local = [-c for c in local]
    centre = [0.0, 0.0, 0.0]
    for name, direction in directions.items():
        middle = sum(spans[name]) / 2
        centre = mathx.add(centre, [c * middle for c in direction])
    radius = 0.0
    for p in points:
        offset = mathx.sub(p, centre)
        along = mathx.dot(offset, axle)
        radius = max(radius, math.sqrt(max(0.0, mathx.dot(offset, offset) - along * along)))
    # The pivot can sit at either end of the axle. Only a radial offset moves the tyre as it rolls.
    offset = mathx.sub(centre, mathx.to_root(node, [0, 0, 0]))
    radial = mathx.cross(offset, axle)
    off = math.sqrt(mathx.dot(radial, radial))
    if off > PIVOT_TOLERANCE:
        report.append(f"WARN {label}: {node.name} turns about an axis {off:.3f} m off its tyre's centre")
    return {"node": node, "rest": node.rotation, "axle": local, "radius": radius}, centre


def _strut(label, spec_strut, art, joints, first_wheel, normal, sink):
    """The node that slides as the tyre rises: the one named, else the leg's outermost joint, which keeps the wheel in
    its fork; along its own axis, else along the rest ground's normal."""
    if spec_strut:
        node = find(art, spec_strut["node"])
        along = mathx.rotate(mathx.world_rotation(node), AXES[AXIS_NAMES.index(spec_strut["axis"])])
    else:
        node = next(j["node"] for j in joints if first_wheel.under(j["node"]))
        along = normal
    cosine = mathx.dot(along, normal)
    if cosine < MIN_STRUT_COSINE:
        raise SpecError(f"{label}: strut axis {spec_strut['axis']} of {node.name} does not point up the leg")
    at = mathx.to_root(node.parent, node.position)
    slide = mathx.sub(mathx.from_root(node.parent, mathx.add(at, [c / cosine for c in along])),
                      mathx.from_root(node.parent, at))
    return {"node": node, "extended": node.position, "slidePerMetre": slide, "restSink": sink}


def build(spec, art, report, wheel_hooks=None):
    """The legs, their nodes as tree nodes; the tree ends with the gear down."""
    gear = spec.data.get("gear") or {}
    rest_up = not gear or gear.get("rest", "up") != "down"
    posed = []
    for leg in gear.get("legs") or []:
        for chunk in leg["chunks"]:
            if chunk.get("axis") is not None and chunk["axis"] not in AXIS_NAMES:
                raise SpecError(f"gear {leg['leg']}: axis {chunk['axis']} is not one of {AXIS_NAMES}")
        wheels = [find(art, name) for name in leg["wheels"]]
        chunks = [find(art, c["chunk"]) for c in leg["chunks"]]
        # A folding fork can turn the tyre relative to the chunk carrying the ground contact.
        # Older contact tables and generic models bind the contact directly to the first wheel.
        owner = (wheel_hooks or {}).get(wheels[0].name)
        carrier = find(art, owner) if owner else wheels[0]
        posed.append((leg, wheels, _joints(spec, leg, chunks, carrier, rest_up, report)))

    legs = []
    for leg, wheel_nodes, joints in posed:
        label = f"gear {leg['leg']}"
        normal = rest_normal(spec)
        contact = spec.body(leg["deployed"])
        wheels, sink, lowest = [], 0.0, float("inf")
        for node in wheel_nodes:
            wheel, centre = _wheel(label, node, report)
            # How far the tyre reaches below the rest ground with the strut extended.
            below = wheel["radius"] - mathx.dot(mathx.sub(centre, contact), normal)
            sink, lowest = max(sink, below) if wheels else below, min(lowest, below)
            wheels.append(wheel)
            report.append(f"wheel {node.name}: axle {AXIS_NAMES[AXES.index(wheel['axle'])]}, radius "
                          f"{wheel['radius']:.4f} m, centre {tuple(round(c, 3) for c in centre)}, "
                          f"{below:.3f} m below the rest ground with the strut extended")
        if sink - lowest > FLOAT_TOLERANCE:
            report.append(f"WARN {label}: its tyres do not share a ground, {sink - lowest:.3f} m apart")
        if sink < -FLOAT_TOLERANCE:
            report.append(f"WARN {label}: the tyre stands {-sink:.3f} m above the rest ground; the hook or the model is off")
        strut = _strut(label, leg.get("strut"), art, joints, wheel_nodes[0], normal, sink)
        report.append(f"  strut {strut['node'].name}: {sink:.3f} m at rest")
        steer = None
        if leg.get("steer"):
            node = find(art, leg["steer"])
            axis, cosine = axis_of(node, [0, 1, 0])
            report.append(f"  steer {node.name}: local axis {AXIS_NAMES[AXES.index(axis)]} (alignment {cosine:.2f})")
            steer = {"node": node, "straight": node.rotation, "axis": axis}
        legs.append({"leg": LEGS[leg["leg"]], "contact": contact, "seconds": leg.get("seconds", SECONDS),
                     "joints": joints, "strut": strut, "steer": steer, "wheels": wheels})
    return legs


def gear_fields(legs, reference):
    """The LandingGearData of DynamicReferenceManager; reference(node) is a node's Transform reference in the prefab."""
    def part(values):
        return {k: reference(v) if k == "node" else v for k, v in values.items()}

    no_steer = {"node": None, "straight": [0, 0, 0, 1], "axis": [0, 1, 0]}
    return {"legs": Array({
        "leg": leg["leg"], "contact": leg["contact"], "seconds": leg["seconds"],
        "joints": Array(part(j) for j in leg["joints"]), "strut": part(leg["strut"]),
        "steer": part(leg["steer"]) if leg["steer"] else no_steer,
        "wheels": Array(part(w) for w in leg["wheels"])} for leg in legs)}

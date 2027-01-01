"""The canopy: the nodes that move with it and the dynamics prefab's canopy data."""
from . import mathx
from .fields import Array
from .il2_instruments import AXES, SHIFT_AXES, SLOTS
from .tree import find

# The share of the canopy's travel over which a part moves, unless the spec gives its own.
WINDOW = [0.0, 1.0]
# The intact chunk's suffix; the hit box and module of a chunk carry its name without it (spec.module_name).
INTACT = "_D0"


def _is_il2(spec):
    return (spec.data.get("frame") or ("il2" if spec.is_il2 else "unity")) == "il2"


def _slide(spec, vector):
    """IL-2 chunkSetLocate xyz in the imported node's own axes (the same chunk frame as the cockpit's)."""
    if not _is_il2(spec):
        return list(vector)
    moved = [0.0, 0.0, 0.0]
    for component, axis in zip(vector, SHIFT_AXES):
        moved = mathx.add(moved, [component * c for c in axis])
    return moved


def _turn(spec, angles):
    """IL-2 chunk angles (yaw, pitch, roll; roll applied first) or Unity Euler degrees, as a local rotation."""
    if not _is_il2(spec):
        return mathx.euler(angles)
    turn = [0, 0, 0, 1]
    for slot, degrees in zip(SLOTS, angles):
        turn = mathx.multiply(turn, mathx.angle_axis(degrees, AXES[slot]))
    return turn


def _parts(spec, art, reference, report, label, entries):
    parts = []
    for part in entries:
        node = find(art, part["chunk"])
        slide = _slide(spec, part.get("slide") or [0, 0, 0])
        turn = _turn(spec, part.get("turn") or [0, 0, 0])
        start, end = part.get("window") or WINDOW
        # The hit boxes and modules that go with the part, so the closed glass does not stay behind when it opens.
        hit_boxes = part.get("hitBoxes")
        if hit_boxes is None:
            hit_boxes = [part["chunk"].replace(INTACT, "")] if label == "canopy" else []
        # The slide is metres along the node's own axes, wherever the node's parents scale it.
        origin = mathx.to_root(node, [0, 0, 0])
        moved = mathx.add(origin, mathx.rotate(mathx.world_rotation(node), slide))
        opened = mathx.from_root(node.parent, moved)
        parts.append({"node": reference(node), "closedPosition": node.position, "openPosition": opened,
                      "closedRotation": node.rotation, "turn": turn, "start": start, "end": end,
                      "hitBoxes": Array(hit_boxes)})
        report.append(f"{label} {node.name}: opens by {tuple(round(c, 3) for c in mathx.sub(moved, origin))} m "
                      f"(model root), window {start}..{end}")
    return Array(parts)


def canopy_fields(spec, art, reference, report):
    """The CanopyData of DynamicReferenceManager; reference(node) is a node's Transform reference in the prefab."""
    return {"parts": _parts(spec, art, reference, report, "canopy", spec.data.get("canopy") or [])}


def air_brake_fields(spec, art, reference, report):
    """The AirBrakeData of DynamicReferenceManager: the same parts as the canopy's, with no hit boxes."""
    brake = spec.data.get("airBrake") or {}
    return {"parts": _parts(spec, art, reference, report, "airBrake", brake.get("parts") or []),
            "opensFlaps": bool(brake.get("opensFlaps"))}

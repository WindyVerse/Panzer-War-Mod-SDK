"""VehicleDamageVisualMono from the chunk names every source follows: <slot>_D0 intact, <slot>_D1.._D9 damaged,
<slot>_CAP the cut face on the parent. The part slot of each chunk comes from the flight model's damage parts."""
from . import mathx
from .fields import Array, unflatten
from .tree import COLLISION_TAG

SOURCE = "DamageVisualGenerator"
TYPE = "ShanghaiWindy.Core.VehicleDamageVisualMono"
INTACT = "_D0"
MAX_LEVEL = 9
LIFETIME, SPIN, DRAG = 20.0, 1.5, 0.1
MIN_SHARE, MAX_SHARE, FALLBACK_SHARE = 0.005, 0.6, 0.05
# InternalModuleState, EDamageVisualMode, EDamageCutTrigger, EDebrisColliderSource
SLIGHT, MIDDLE, CRITICAL, SERIOUS, DESTROYED = 2, 3, 4, 5, 6
OBJECT, RENDERER = 0, 1
NO_TRIGGER, CUT_SIGNAL = 0, 2
SUBTREE_CONVEX = 1
# The first hits already show the D1 bullet holes, before the part's flight damage starts.
STEPS = [(SLIGHT, 1), (MIDDLE, 1), (CRITICAL, 2), (SERIOUS, 3), (DESTROYED, 3)]


def ref(node):
    """A node's Transform; paths are resolved when the manifest is written."""
    return None if node is None else NodeRef(node)


class NodeRef:
    def __init__(self, node):
        self.node = node

    def value(self):
        return {"$component": [self.node.path, "UnityEngine.Transform", 0]}


def _target(node, mode):
    return {"target": ref(node), "mode": mode}


def _volume(node):
    vertices = [mathx.to_root(node, v) for v in node.mesh["vertices"]]
    triangles = node.mesh["triangles"]
    total = 0.0
    for i in range(0, len(triangles) - 2, 3):
        a, b, c = (vertices[triangles[i + k]] for k in range(3))
        total += mathx.dot(a, mathx.cross(b, c))
    return abs(total / 6)


def modules(spec):
    """(module name, chunk) of the spec's modules."""
    return [(m.get("name") or m["chunk"].replace(INTACT, ""), m["chunk"]) for m in spec.data.get("modules") or []]


def part_chunk(module):
    """The chunk whose look a spec module drives: that of the part il2Part names, else the module's own. A landing gear
    module sits on the strut, and its part is the whole leg."""
    part = module.get("il2Part")
    return part + INTACT if part and part != "none" else module.get("chunk")


def part_chunks(spec):
    """(module name, part chunk) of the spec's modules."""
    return [(name, part_chunk(m)) for (name, _), m in zip(modules(spec), spec.data.get("modules") or [])]


def build(spec, art, inspect, report):
    """The component's nested fields."""
    nodes, duplicates = {}, set()
    for node in art.walk():
        if node is art or COLLISION_TAG in node.name:
            continue
        if node.name in nodes:
            duplicates.add(node.name)
        else:
            nodes[node.name] = node
    # A part's share of the aircraft's mass, taken as its share of the closed __col_ volume.
    pieces = [(n, _volume(n)) for n in art.walk()
              if COLLISION_TAG in n.name and n.mesh and "vertices" in n.mesh]
    total = sum(v for _, v in pieces)

    def share(part):
        if total <= 0:
            return FALLBACK_SHARE
        inside = sum(v for n, v in pieces if n.under(part))
        return min(max(inside / total, MIN_SHARE), MAX_SHARE) if inside > 0 else FALLBACK_SHARE

    entries, summary, notes = Array(), [], []
    for module, chunk in part_chunks(spec):
        if not chunk or not chunk.endswith(INTACT):
            continue
        intact = nodes.get(chunk)
        if intact is None:
            notes.append(f"{module}: chunk {chunk} not in the model")
            continue
        slot = chunk[:-len(INTACT)]
        if chunk in duplicates:
            notes.append(f"{module}: chunk {chunk} is not unique")
        entry = _entry(module, slot, intact, nodes, inspect, share, summary)
        if entry is not None:
            entries.append(entry)

    value = {"source": SOURCE, "modules": entries, "wreckVfx": Array(), "maxDebris": 6, "restSeconds": 4.0}
    kept = _carry(inspect.get("previous", {}).get(f"Art/{spec.model_stem}.prefab"), art, value, notes)
    shown = _switch_on_shown(value["modules"])
    cuts = [e for e in value["modules"] if e["cut"]["trigger"] != NO_TRIGGER]
    report.append(f"damage visuals: {len(value['modules'])} module(s), "
                  f"{sum(bool(e['states']) for e in value['modules'])} with states, {len(cuts)} cut "
                  f"({sum(bool(e['cut']['show']) for e in cuts)} with a cap), {kept} kept from the last build, "
                  f"{shown} hidden renderer(s) switched on for showing")
    report.append("  " + ", ".join(summary))
    report.extend(f"WARN damage visuals: {n}" for n in notes)
    return value


def _entry(module, slot, intact, nodes, inspect, share, summary):
    levels = {n: nodes[f"{slot}_D{n}"] for n in range(1, MAX_LEVEL + 1) if f"{slot}_D{n}" in nodes}
    cap = nodes.get(slot + "_CAP")
    part = inspect["partSlots"][slot]
    is_part = part != inspect["partCount"] - 1

    # A part chunk hides by itself and keeps its children (other parts and its D levels); a figure that is no
    # part, such as the pilot, is hidden whole.
    states = Array()
    for state, level in STEPS:
        # Those figures change on death, not per hit.
        if not is_part and state != DESTROYED:
            continue
        limit = level if is_part else MAX_LEVEL
        shown = next((levels[n] for n in range(limit, 0, -1) if n in levels), None)
        if shown is None:
            continue
        mode = RENDERER if is_part or shown.under(intact) else OBJECT
        states.append({"state": state, "show": Array([_target(shown, OBJECT)]),
                       "hide": Array([_target(intact, mode)]), "vfx": Array()})

    # Every <slot>_D subtree goes, <slot>_CAP shows and the chunk falls as a wreckage; CF is the host's kill.
    cut = {"trigger": NO_TRIGGER, "hide": Array(), "show": Array(), "vfx": Array(), "debris": Array()}
    if is_part and part != inspect["slotCF"]:
        cut["trigger"] = CUT_SIGNAL
        cut["hide"] = Array([_target(intact, OBJECT)])
        cut["show"] = Array([_target(cap, OBJECT)] if cap else [])
        cut["debris"] = Array([{"root": ref(intact), "massShare": share(intact), "lifetime": LIFETIME, "spin": SPIN,
                                "drag": DRAG, "collider": SUBTREE_CONVEX, "vfxSpawnName": ""}])
    named = " ".join(f"D{n}" for n in sorted(levels)) or "-"
    summary.append(f"{module} [{named}{' CAP' if cap else ''}{' cut' if cut['trigger'] else ''}]")
    if not states and cut["trigger"] == NO_TRIGGER:
        return None
    return {"moduleName": module, "keepOnRebuild": False, "states": states, "cut": cut}


def _carry(previous, art, value, notes):
    """Hand-made entries and the wreck settings come over from the prefab being replaced."""
    root = (previous or {}).get("nodes", {}).get(".", {})
    component = next((c for c in root.get("components", []) if c["type"] == TYPE), None)
    if component is None:
        return 0
    old = unflatten(component["fields"])
    by_path = {n.path: n for n in art.walk()}

    def convert(item):
        if isinstance(item, Array):
            return Array(convert(i) for i in item)
        if isinstance(item, dict):
            return {k: convert(v) for k, v in item.items()}
        if isinstance(item, str) and item.startswith("node:"):
            path = item[5:].rsplit("#", 1)[0]
            if path not in by_path:
                notes.append(f"kept entry object {path} is gone from the model")
            return ref(by_path.get(path))
        return item

    kept = 0
    for entry in old.get("modules", []):
        if not entry.get("keepOnRebuild"):
            continue
        entries = value["modules"]
        entries[:] = [e for e in entries if e["moduleName"] != entry["moduleName"]]
        entries.append(convert(entry))
        kept += 1
    for key in ("wreckVfx", "maxDebris", "restSeconds"):
        value[key] = convert(old[key])
    return kept


def _switch_on_shown(entries):
    """The importer saves hidden chunks inactive with the renderer off; the runtime shows a GameObject and never
    touches Renderer.enabled, so a node it may show keeps its renderer on and stays hidden by inactivity."""
    count = 0
    for entry in entries:
        targets = [t for s in entry["states"] for t in s["show"]] + list(entry["cut"]["show"])
        for t in targets:
            if t["mode"] != OBJECT or t["target"] is None:
                continue
            node = t["target"].node
            if node.renderer is None or node.renderer["enabled"] or node.active:
                continue
            node.renderer["enabled"] = True
            count += 1
    return count

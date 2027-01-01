"""VehicleDamageVisualMono from the chunk names every source follows: <slot>_D0 intact, <slot>_D1.._D9 damaged,
<slot>_CAP the cut face on the parent. The part slot of each chunk comes from the flight model's damage parts."""
import re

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
# Engine<n> carries Prop<n>_D0 (blades), PropRot<n>_D0 (spinning disc) and Prop<n>_D1 (damaged blades): Aircraft.Props.
ENGINE_SLOT = re.compile(r"Engine(\d+)")
# A fire point this far outside a part's collision boxes (m) still sits on that part.
MOUNT_REACH = 0.3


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
    """Include explicit visual owners from fitted modules without a source collider.

    An 'of' mesh is only a geometry reference. Several modules may borrow it,
    so it must not implicitly take ownership of the visible damage states.
    """
    pairs = [(name, part_chunk(m)) for (name, _), m in zip(modules(spec), spec.data.get("modules") or [])]
    pairs.extend((m["name"], m["visualChunk"]) for m in spec.damage_links() if m.get("visualChunk"))
    return pairs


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

    aliases = {m.get("name") or m["chunk"].replace(INTACT, ""): m["stateChunks"]
               for m in spec.data.get("modules") or [] if m.get("stateChunks")}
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
        entry = _entry(module, slot, intact, nodes, inspect, share, summary, aliases.get(module))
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


def _entry(module, slot, intact, nodes, inspect, share, summary, aliases=None):
    levels = {n: nodes[f"{slot}_D{n}"] for n in range(1, MAX_LEVEL + 1) if f"{slot}_D{n}" in nodes}
    # Only the visual state changes. The physical part, cut root and mass still follow the model's part slot.
    for level, name in (aliases or {}).items():
        if level != "D0":
            levels[int(level[1:])] = nodes[name]
    owners = (aliases or {}).get("D0")
    if isinstance(owners, str):
        owners = [owners]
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
        hidden = Array([_target(nodes[name], RENDERER) for name in owners] if owners else [_target(intact, mode)])
        states.append({"state": state, "show": Array([_target(shown, OBJECT)]),
                       "hide": hidden, "vfx": Array()})

    # Every <slot>_D subtree goes, <slot>_CAP shows and the chunk falls as a wreckage; CF is the host's kill.
    cut = {"trigger": NO_TRIGGER, "hide": Array(), "show": Array(), "vfx": Array(), "debris": Array()}
    if is_part and part != inspect["slotCF"]:
        cut["trigger"] = CUT_SIGNAL
        # A cut falls back to the current damage state for every target it leaves untouched.
        # A painted companion or a sibling damage level can live outside the debris subtree.
        roots = [intact]
        for node in [nodes[name] for name in owners or []] + list(levels.values()):
            if any(node.under(root) for root in roots):
                continue
            if cap and cap.under(node):
                raise ValueError(f"{module}: hiding {node.name} on cut would also hide {cap.name}")
            roots.append(node)
        cut["hide"] = Array([_target(root, OBJECT) for root in roots])
        cut["show"] = Array([_target(cap, OBJECT)] if cap else [])
        cut["debris"] = Array([{"root": ref(intact), "massShare": share(intact), "lifetime": LIFETIME, "spin": SPIN,
                                "drag": DRAG, "collider": SUBTREE_CONVEX, "vfxSpawnName": ""}])
    propeller = _propeller(slot, nodes)
    named = " ".join(f"D{n}" for n in sorted(levels)) or "-"
    summary.append(f"{module} [{named}{' CAP' if cap else ''}{' cut' if cut['trigger'] else ''}"
                   f"{' prop' if propeller['show'] else ''}]")
    if not states and cut["trigger"] == NO_TRIGGER and not propeller["show"]:
        return None
    return {"moduleName": module, "keepOnRebuild": False, "states": states, "cut": cut, "propeller": propeller}


def _propeller(slot, nodes):
    """An engine's damaged propeller (Aircraft.hitProp): the blades and the disc stop rendering, the damaged blades
    show. The blades keep their children, so both hide by renderer."""
    block = {"hide": Array(), "show": Array()}
    match = ENGINE_SLOT.fullmatch(slot)
    damaged = nodes.get(f"Prop{match.group(1)}_D1") if match else None
    if damaged is None:
        return block
    for name in (f"Prop{match.group(1)}_D0", f"PropRot{match.group(1)}_D0"):
        node = nodes.get(name)
        if node is not None and node.renderer is not None:
            block["hide"].append(_target(node, RENDERER))
    block["show"].append(_target(damaged, OBJECT))
    return block


def mounts(spec, posed, positions, inspect, report):
    """Per fire point name, the module whose cut section carries it (FlightFireData.mountModules): points[].module
    when the spec states it, else the separable part whose collision boxes hold the point, the smallest box first
    and then the nearest within MOUNT_REACH. "" is the fuselage."""
    separable = {}
    for module, chunk in part_chunks(spec):
        slot = chunk[:-len(INTACT)] if chunk and chunk.endswith(INTACT) else None
        part = inspect["partSlots"].get(slot) if slot else None
        if part is not None and part != inspect["partCount"] - 1 and part != inspect["slotCF"]:
            separable[chunk] = module
    boxes = []
    for chunk, _, matrix, vertices in posed.collisions:
        if chunk not in separable:
            continue
        points = [mathx.transform_point(matrix, v) for v in vertices]
        low = [min(p[k] for p in points) for k in range(3)]
        high = [max(p[k] for p in points) for k in range(3)]
        size = (high[0] - low[0]) * (high[1] - low[1]) * (high[2] - low[2])
        boxes.append((separable[chunk], low, high, size))
    result = {}
    for point in spec.data.get("points") or []:
        if "module" in point:
            result[point["name"]] = point["module"] or ""
            continue
        position = positions[point["name"]]
        best = None
        for module, low, high, size in boxes:
            gap = max(max(low[k] - position[k], 0.0, position[k] - high[k]) for k in range(3))
            if gap <= MOUNT_REACH and (best is None or (gap, size) < best[0]):
                best = ((gap, size), module)
        result[point["name"]] = best[1] if best else ""
    mounted = {k: v for k, v in result.items() if v}
    if mounted:
        report.append("gun mounts: " + ", ".join(f"{k} on {v}" for k, v in mounted.items()))
    return result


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
        propeller = entry.get("propeller") or {"show": []}
        targets = [t for s in entry["states"] for t in s["show"]] + list(entry["cut"]["show"]) + list(propeller["show"])
        for t in targets:
            if t["mode"] != OBJECT or t["target"] is None:
                continue
            node = t["target"].node
            if node.renderer is None or node.renderer["enabled"] or node.active:
                continue
            node.renderer["enabled"] = True
            count += 1
    return count

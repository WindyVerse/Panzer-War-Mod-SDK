"""The build manifest's art part: the art prefab, its gear down."""
from . import damage_visual, gear, mathx
from .fields import Array, flatten
from .import_plan import aircraft_path, airframe_materials
from .tree import COLLISION_TAG, Node, art_tree, find

RENDERER = "UnityEngine.MeshRenderer"
TRANSPARENT_COMPONENT = "ShanghaiWindy.Core.CoreRPMatComponent"


class Posed:
    """The art tree with the gear down, its gear's legs (gear.build), and what the hit box takes from it before anything
    is removed."""

    def __init__(self, art, legs):
        self.art = art
        self.gear = legs
        # Per chunk name: root-space position and rotation. Namesakes: the last one wins.
        self.chunk_pose = {n.name: (mathx.to_root(n, [0, 0, 0]), mathx.world_rotation(n))
                           for n in art.walk() if n is not art and COLLISION_TAG not in n.name}
        # (chunk name, path in the model, matrix to root space, vertices)
        self.collisions = [(n.name[:n.name.index(COLLISION_TAG)], n.source[len("Model/"):], mathx.local_to_root(n),
                            n.mesh["vertices"])
                           for n in art.walk() if COLLISION_TAG in n.name and n.mesh and "vertices" in n.mesh]


def _strip_collisions(art):
    """D0 collision pieces stay, inactive and without a renderer (Pack merges them); the others go."""
    removed, stripped = [], []
    for node in [n for n in art.walk() if COLLISION_TAG in n.name]:
        if node.parent is None or any(node.under(gone) for gone in removed):
            continue
        if node.parent.name.endswith("_D0"):
            if node.renderer is not None:
                stripped.append(node)
                node.renderer = None
            node.active = False
        else:
            removed.append(node)
    for node in removed:
        node.remove()
    return removed, stripped


def _visibility(spec, art, hidden, report):
    """A hidden node whose children are visible keeps only its renderer off (IL-2 hides chunk by chunk)."""
    inactive = set(spec.data.get("inactive") or [])
    renderer_only = deactivated = 0
    for node in art.walk():
        if node.name in inactive:
            if node.renderer is not None:
                node.renderer["enabled"] = True
            node.active = False
            deactivated += 1
            continue
        if node.renderer is not None:
            node.renderer["enabled"] = node.name not in hidden
        if node.name not in hidden:
            continue
        if any(c.name not in hidden for c in node.walk() if c is not node):
            renderer_only += 1
        else:
            node.active = False
            deactivated += 1
    report.append(f"visibility: {len(hidden)} hidden in the model info, {renderer_only} renderer-only, "
                  f"{deactivated} inactive")


def plan(spec, info, inspect, model_hooks, wheel_hooks=None):
    """(ops, report, the posed model for the later steps)."""
    report = []
    art = art_tree(spec.model_stem, inspect)
    before = {node: (list(node.rotation), node.active, node.renderer and node.renderer["enabled"])
              for node in art.walk()}
    posed = Posed(art, gear.build(spec, art, report, wheel_hooks))
    removed, stripped = _strip_collisions(art)
    _visibility(spec, art, set(info["hidden"]), report)
    damage = damage_visual.build(spec, art, inspect, report)
    imported = list(art.walk())[1:]
    points = [Node(p["name"], art, model_hooks[p["hook"]] if "hook" in p else spec.body(p["at"]))
              for p in spec.data.get("points") or []]

    transparent = {aircraft_path(spec, reference["$asset"]) for reference, runtime
                   in airframe_materials(info["materials"]).bindings if runtime}
    mat_data = {"$asset": f"Art/{spec.model_stem}_CoreRPMatData.asset"}
    edits, tagged = [], 0
    for node in removed:
        edits.append({"node": node.source, "delete": True})
    for node in imported:
        rotation, active, enabled = before[node]
        edit = {}
        components = []
        if node.rotation != rotation:
            components.append({"type": "UnityEngine.Transform", "fields": {"m_LocalRotation": node.rotation}})
        if node.active != active:
            edit["active"] = node.active
        if node in stripped:
            edit["removeComponents"] = [RENDERER]
        elif node.renderer is not None:
            if node.renderer["enabled"] != enabled:
                components.append({"type": RENDERER, "fields": {"m_Enabled": node.renderer["enabled"]}})
            if transparent.intersection(node.renderer["materials"]):
                components.append({"type": TRANSPARENT_COMPONENT, "fields": {"matData": mat_data}})
                tagged += 1
        if components:
            edit["components"] = components
        if edit:
            edits.append({"node": node.source, **edit})
    report.append(f"transparency components: {tagged}")

    fields = {k: v.value() if isinstance(v, damage_visual.NodeRef) else v for k, v in flatten(damage).items()}
    root_components = [{"type": damage_visual.TYPE, "fields": fields}]
    children = [{"name": "Model", "instance": {"$asset": f"Art/{spec.model_file}"}, "unpack": True}]
    children += [{"name": p.name, "components": [
        {"type": "UnityEngine.Transform", "fields": {"m_LocalPosition": p.position}}]} for p in points]

    report.extend(f"point {p.name}: {_point(p.position)}" for p in points)
    report.extend(f"prop pivot {e['pivot']}: {_point(mathx.to_root(find(art, e['pivot']), [0, 0, 0]))}"
                  for e in spec.data.get("engines") or [])

    prefab = {"op": "prefab", "path": f"Art/{spec.model_stem}.prefab",
              "root": {"name": spec.model_stem, "components": root_components, "children": children},
              "edits": edits}
    return [prefab], report, posed


def _point(p):
    return f"({p[0]:.3f}, {p[1]:.3f}, {p[2]:.3f})"

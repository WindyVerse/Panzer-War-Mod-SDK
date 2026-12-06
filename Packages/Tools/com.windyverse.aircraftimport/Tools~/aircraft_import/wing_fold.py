"""Folding wings: the dynamics prefab's wing fold data."""
from . import mathx
from .fields import Array
from .gear import AXES, AXIS_NAMES
from .spec import module_name
from .tree import find


def _carried(spec, node):
    """The hit box prefab's nodes on the panel: the modules of the chunks it turns with it."""
    chunks = {n.name for n in node.walk()}
    names = []
    for m in spec.data.get("modules") or []:
        if m["chunk"] in chunks:
            names.append(module_name(m))
    for m in spec.damage_modules():
        if m.get("name") and m.get("of") in chunks:
            names.append(m["name"])
    return list(dict.fromkeys(names))


def _keys(curve):
    return Array({"position": position, "degrees": degrees} for position, degrees in curve)


def fold_fields(spec, art, reference, report):
    """The WingFoldData of DynamicReferenceManager; reference(node) is a node's Transform reference in the prefab."""
    panels = []
    for panel in spec.data.get("wingFold") or []:
        node = find(art, panel["chunk"])
        axis = AXES[AXIS_NAMES.index(panel["axis"])]
        carried = _carried(spec, node)
        panels.append({"node": reference(node), "spread": node.rotation, "axis": axis,
                       "folding": _keys(panel["folding"]), "spreading": _keys(panel["spreading"]),
                       "carried": Array(carried)})
        hinge = mathx.rotate(mathx.world_rotation(node), axis)
        report.append(f"wing fold {node.name}: hinge axis {tuple(round(c, 3) for c in hinge)}, carries {', '.join(carried)}")
    return {"panels": Array(panels)}

"""The dynamics prefab: the art prefab as "Refer" beside the flight components."""
import uuid

from . import mathx
from .fields import Array
from .gear import AXES, AXIS_NAMES, axis_of, gear_fields
from .hitbox import component, transform
from .spec import SpecError
from .tree import find
from .wing_fold import fold_fields
from .canopy import air_brake_fields, canopy_fields

ENGINE = "ShanghaiWindy.Core.Engine"
SURFACE_GROUPS = ["WingCenter", "WingOuter", "HStab", "VStab"]
# A positive Transform.Rotate about world +x lifts a point aft of the hinge; about world +y it swings it left.
HINGES = {"up": [1, 0, 0], "down": [-1, 0, 0], "right": [0, -1, 0], "left": [0, 1, 0]}


def engine_guids(spec, previous):
    """Module links survive a rebuild: the previous dynamics prefab's engines keep their guids, in order."""
    nodes = previous.get(f"{spec.short_name}_DynamicsData.prefab", {}).get("nodes", {})
    old = [c["fields"].get("moduleGuid") for n in nodes.values() for c in n["components"] if c["type"] == ENGINE]
    return [old[i] if i < len(old) and old[i] else str(uuid.uuid4()) for i in range(len(spec.data["engines"]))]


def _refer(node):
    return f"Refer/{node.path}" if node.path else "Refer"


def _transform_ref(node):
    return {"$component": [_refer(node), "UnityEngine.Transform", 0]}


def _object_ref(node):
    return {"$node": _refer(node)}


def plan(spec, posed, guids, report):
    data, art = spec.data, posed.art
    children, wing_paths, engine_paths = [], [], []

    for i, e in enumerate(data["engines"]):
        name = "Engine" if i == 0 else f"Engine{i + 1}"
        prop = find(art, e["pivot"])
        position = mathx.to_root(prop, [0, 0, 0])
        axis, _ = axis_of(prop, [0, 0, 1])
        fields = {"AnimatedPropellerPivot": _transform_ref(prop), "AnimatedPropellerPivotRotateAxis": axis,
                  "SlowPropeller": _object_ref(prop), "FastPropeller": _object_ref(find(art, e["fastProp"]))}
        fields.update(e.get("fields") or {})
        fields.update({
            "engineSoundData": {"$asset": e["sound"]},
            "PercentageForceAppliedVSAirspeedKTS": {"$curve": e["thrustCurve"], "tangents": "zero"},
            "moduleGuid": guids[i],
        })
        children.append({"name": name, "components": [transform(position), component(ENGINE, **fields)]})
        engine_paths.append(f"Dynamics/{name}")
        report.append(f"engine {i} at {tuple(round(c, 3) for c in position)}, prop axis "
                      f"{AXIS_NAMES[AXES.index(axis)]}")

    children.append({"name": "CG", "components": [transform(data.get("cg") or [0, 0, 0]),
                                                  component("CenterOfGravity")]})

    surfaces = data.get("surfaces") or []
    by_name = {s["name"]: s for s in surfaces}
    placed, groups = set(), {g: [] for g in SURFACE_GROUPS}

    def control(s, path):
        chunk = find(art, s["chunk"])
        direction = HINGES[s["te"]]
        axis, alignment = axis_of(chunk, direction)
        report.append(f"surface {s['name']}: {chunk.name} local axis {AXIS_NAMES[AXES.index(axis)]} "
                      f"(alignment {alignment:.2f})")
        if alignment < 0.7:
            report.append(f"WARN surface {s['name']}: the chunk has no local axis within 45 deg of its hinge")
        if s["group"] not in groups:
            raise SpecError(f"surfaces.{s['name']}: group must be one of {SURFACE_GROUPS}")
        placed.add(s["name"])
        groups[s["group"]].append({"$component": [path, "ControlSurface", 0]})
        # AnimationCurve.Linear(0, 0, 1, 1)
        line = {"keys": [[0, 0, 0, 1, 0, 0, 0], [1, 1, 1, 0, 0, 0, 0]], "pre": 8, "post": 8}
        return component("ControlSurface", Model=_object_ref(chunk), ModelRotationAxis=axis,
                         MaxDeflectionDegrees=s["max"], InputCurve=line)

    for w in data.get("wings") or []:
        path = f"Dynamics/{w['name']}"
        rotation = w.get("rot") or [0, 0, 0]
        at = transform(w.get("pos") or [0, 0, 0], mathx.euler(rotation), w.get("scale") or [0, 0, 0])
        components = [at, component("UnityEngine.BoxCollider", m_Size=[1.0, 0.1, 1.0]), component("Wing")]
        if w.get("surface") is not None:
            if w["surface"] not in by_name:
                raise SpecError(f"wings.{w['name']}: no surface {w['surface']}")
            components.append(control(by_name[w["surface"]], path))
        children.append({"name": w["name"], "components": components})
        wing_paths.append(path)

    # A ControlSurface requires a Wing, so a surface without a wing box still counts as one.
    for s in surfaces:
        if s["name"] not in placed:
            path = f"Dynamics/{s['name']}"
            children.append({"name": s["name"], "components": [component("Wing"), control(s, path)]})
            wing_paths.append(path)

    fuselage = data["fuselage"]
    children.append({"name": "Fuselage", "components": [component(
        "UnityEngine.BoxCollider", m_Center=fuselage.get("center") or [0, 0, 0],
        m_Size=fuselage.get("size") or [0, 0, 0])]})

    def components(paths, kind):
        return Array({"$component": [p, kind, 0]} for p in paths)

    manager = component(
        "DynamicReferenceManager", landingGear=gear_fields(posed.gear, _transform_ref),
        wingFold=fold_fields(spec, art, _transform_ref, report),
        canopy=canopy_fields(spec, art, _transform_ref, report),
        airBrake=air_brake_fields(spec, art, _transform_ref, report), Engines=components(engine_paths, "Engine"),
        WingCenterControls=Array(groups["WingCenter"]), WingOuterControls=Array(groups["WingOuter"]),
        HStabilatorControls=Array(groups["HStab"]), VStabilatorControls=Array(groups["VStab"]),
        Wings=components(wing_paths, "Wing"), wheelBrakes=Array(),
        steerableNosewheels=Array(), rotationControls=Array(), tailRotors=Array())
    name = f"{spec.short_name}_DynamicsData"
    root = {"name": name, "children": [
        {"name": "Refer", "instance": {"$asset": f"Art/{spec.model_stem}.prefab"}},
        {"name": "Dynamics", "components": [manager], "children": children}]}
    return [{"op": "prefab", "path": f"{name}.prefab", "root": root}]

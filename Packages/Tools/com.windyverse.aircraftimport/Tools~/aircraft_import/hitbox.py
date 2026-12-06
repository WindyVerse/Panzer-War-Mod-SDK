"""The hit box prefab: one shell and one module box per chunk, from the chunk's collision pieces."""
from . import mathx, templates
from .fields import Array, flatten
from .spec import SpecError, module_name

HITBOX_LAYER, INTERNAL_HITBOX_LAYER = 12, 14
MIN_SIDE = 0.05


def component(kind, **fields):
    return {"type": kind if "." in kind else f"ShanghaiWindy.Core.{kind}", "fields": flatten(fields)}


def transform(position, rotation=None, scale=None):
    fields = {"m_LocalPosition": list(position)}
    if rotation is not None:
        fields["m_LocalRotation"] = list(rotation)
    if scale is not None:
        fields["m_LocalScale"] = list(scale)
    return component("UnityEngine.Transform", **fields)


def _solid(mesh, material):
    """What a shell and a module box share: the visible mesh, its collider and a kinematic body."""
    return [component("UnityEngine.MeshFilter", m_Mesh=mesh),
            component("UnityEngine.MeshRenderer", m_Materials=Array([material])),
            component("UnityEngine.MeshCollider", m_Mesh=mesh),
            component("UnityEngine.Rigidbody", m_IsKinematic=True, m_UseGravity=False, m_Mass=1.0)]


def _engine_fields(fields, m, engine_guids, label):
    """An engine module's link to its engine, or the flag that makes it control every engine no module links."""
    engine = m.get("engine", -1)
    if engine >= 0:
        if engine >= len(engine_guids):
            raise SpecError(f"{label}: no engine {engine}")
        fields["connectedModuleGuids"] = Array([engine_guids[engine]])
    if m.get("controlsUnlinkedEngines"):
        fields["controlsUnlinkedEngines"] = True


class ModuleBox:
    def __init__(self, inspect):
        module_box = templates.active().module_box
        shared = inspect["shared"][module_box]
        self.mesh = shared["meshes"][0]
        self.reference = {"$asset": module_box, "sub": f"Mesh/{self.mesh['name']}"}
        materials = shared["materials"]
        self.material = {"$asset": module_box, "sub": f"Material/{materials[0]}"} if materials else None

    def node(self, name, position, rotation, center, size, module):
        scale = [max(MIN_SIDE, size[i]) / self.mesh["size"][i] for i in range(3)]
        offset = [center[i] - self.mesh["center"][i] * scale[i] for i in range(3)]
        position = mathx.add(position, mathx.rotate(rotation, offset))
        return {"name": name, "layer": INTERNAL_HITBOX_LAYER,
                "components": [transform(position, rotation, scale)] + _solid(self.reference, self.material)
                + [component("InternalModule", **module)]}


def plan(spec, posed, inspect, engine_guids, report):
    box = ModuleBox(inspect)
    meshes, shells, modules = [], [], []
    model = {"$asset": f"Art/{spec.model_file}"}
    for m in spec.data.get("modules") or []:
        chunk = m["chunk"]
        name = module_name(m)
        parts = [c for c in posed.collisions if c[0] == chunk]
        if not parts or chunk not in posed.chunk_pose:
            report.append(f"WARN module {name}: chunk {chunk} has no __col_ pieces, skipped")
            continue
        position, rotation = posed.chunk_pose[chunk]
        from_root = mathx.rigid_inverse(position, rotation)
        placed, points = [], []
        for _, source, to_root, vertices in parts:
            matrix = mathx.matmul(from_root, to_root)
            placed.append({"model": model, "node": source, "matrix": [v for row in matrix for v in row]})
            points += [mathx.transform_point(matrix, v) for v in vertices]
        path = f"HitBox/{chunk}.asset"
        meshes.append({"op": "mesh.combine", "path": path, "parts": placed})
        low = [min(p[i] for p in points) for i in range(3)]
        high = [max(p[i] for p in points) for i in range(3)]
        mesh = {"$asset": path}
        if m.get("shell", True):
            armor = m.get("armor")
            armor = 1 if armor is None else armor
            shells.append({"name": name, "layer": HITBOX_LAYER,
                           "components": [transform(position, rotation)] + _solid(mesh, {"$asset": templates.active().shell_material})
                           + [component("HitBox", Armor=armor, AntiHEATArmor=armor)]})
        fields = {"moduleType": m["type"], "HitPoint": m["hp"], "internalArmor": m.get("armor") or 0,
                  "isDriver": m.get("driver", False), "isOilCatchFire": m.get("oilFire", True)}
        _engine_fields(fields, m, engine_guids, f"modules.{name}")
        center = [(low[i] + high[i]) / 2 for i in range(3)]
        size = [(high[i] - low[i]) * 0.9 for i in range(3)]
        modules.append(box.node(name, position, rotation, center, size, fields))

    for x in spec.data.get("extraModules") or []:
        fields = {"moduleType": x["type"], "HitPoint": x["hp"], "internalArmor": x.get("armor") or 0,
                  "isOilCatchFire": x.get("oilFire", True)}
        _engine_fields(fields, x, engine_guids, f"extraModules.{x['name']}")
        modules.append(box.node(x["name"], spec.body(x["center"]), [0, 0, 0, 1], [0, 0, 0],
                                spec.body_size(x["size"]), fields))

    report.append(f"hitbox: {len(shells)} shells, {len(modules)} modules")
    root = {"name": f"{spec.name}_VehicleHitBox", "components": [component("VehicleHitBoxManagement")],
            "children": [{"name": "HitBox", "children": shells}, {"name": "InternalModule", "children": modules}]}
    return meshes + [{"op": "prefab", "path": f"{spec.name}_VehicleHitBox.prefab", "root": root}]

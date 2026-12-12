"""The build manifest: art, bullets, hit box, dynamics prefab and data assets, in that order."""
import json
import math
import os

from . import art, check, cockpit, damage_visual, data, dynamics, gear, hitbox, templates
from .spec import SpecError
from .import_plan import airframe_materials
from .tree import COLLISION_TAG, art_tree


def inspect_request(spec, previous=None):
    """Parameters of AircraftInspect.Model for this aircraft, besides out."""
    parts = [chunk.replace("_D0", "") for _, chunk in damage_visual.part_chunks(spec) if chunk]
    kept = [f"Art/{spec.model_stem}.prefab", f"{spec.short_name}_DynamicsData.prefab",
            f"{spec.name}_FlightTextData.asset", f"{spec.name}_VehicleHitBox.asset", f"{spec.name}.asset"]
    meshes = [f"*{COLLISION_TAG}*"] + gear.wheel_names(spec)
    return {"model": f"{spec.folder}/Art/{spec.model_file}", "meshes": ";".join(meshes),
            "parts": ";".join(dict.fromkeys(parts)), "shared": templates.active().module_box,
            "previousFolder": previous or spec.folder, "previous": ";".join(kept)}


def register_group(spec, project):
    """The build group Register adds the aircraft to: the spec's group, else the project's registerGroup."""
    chosen = templates.active()
    group = spec.data.get("group") or chosen.register_group
    if not group:
        raise SpecError(f"group missing: the {chosen.project} templates have no project-wide group, so the spec names "
                        "its pack's VehicleBuildGroup")
    if not os.path.isfile(project.file(group)):
        raise SpecError(f"group {group} does not exist in {project.directory}")
    return group


def expect(spec, project, info):
    """What the editor-side steps (Profile, Validate, Pack, Thumbnail, Register) read from the manifest."""
    # The editor validates visible state owners against modules, not the internal-only extras.
    fitted = spec.damage_links()
    return {
        "vehicleName": spec.name, "modelFile": spec.model_file, "group": register_group(spec, project),
        "modules": [name for name, _ in damage_visual.part_chunks(spec)],
        "extraModules": [m["name"] for m in (spec.data.get("extraModules") or []) + fitted
                         if not m.get("visualChunk")],
        "weapons": len(spec.data.get("weapons") or []),
        "materials": [op["path"] for op in airframe_materials(info["materials"]).writes],
    }


def _require(problems):
    if problems:
        raise SpecError("Build refused:\n  " + "\n  ".join(problems))


def plan(spec, project, info, inspect):
    _require(check.body(spec))
    _require(check.parked(spec))
    _require(check.nodes(spec, art_tree(spec.model_stem, inspect)))
    points = spec.data.get("points") or []
    model_hooks, wheel_hooks = {}, {}
    if any("hook" in p for p in points) or (spec.is_il2 and spec.data.get("gear")):
        table = project.file(f"{spec.folder}/IL2/{spec.model_stem}-contacts.json")
        with open(table, encoding="utf-8-sig") as source:
            contacts = json.load(source)
        model_hooks = contacts.get("modelHooks", {})
        if spec.is_il2:
            wheel_hooks = {h["wheelChunk"]: h["chunk"] for h in contacts.get("wheelHooks") or []
                           if h.get("wheelChunk") and h.get("chunk")}
        for point in points:
            if "hook" not in point:
                continue
            name = point["hook"]
            if not isinstance(model_hooks, dict) or name not in model_hooks:
                raise SpecError(f"{table}: no model hook {name} for {point['name']}; check the name or re-export contacts")
            position = model_hooks[name]
            if (not isinstance(position, list) or len(position) != 3
                    or any(type(v) not in (int, float) or not math.isfinite(v) for v in position)):
                raise SpecError(f"{table}: model hook {name} needs three finite coordinates")
    ops, report, posed = art.plan(spec, info, inspect, model_hooks, wheel_hooks)
    previous = inspect.get("previous", {})
    guids = dynamics.engine_guids(spec, previous)
    bullet_ops, assembles = data.bullets(spec, report)
    hitbox_ops = hitbox.plan(spec, posed, inspect, guids, report)
    dynamics_ops = dynamics.plan(spec, posed, guids, report)
    cockpit_ops = [op for position in cockpit.positions(spec)
                   for op in cockpit.build_ops(spec, project, report, position)]
    positions = {p["name"]: model_hooks[p["hook"]] if "hook" in p else spec.body(p["at"]) for p in points}
    mounts = damage_visual.mounts(spec, posed, positions, inspect, report)
    data_ops = data.plan(spec, project, previous, assembles, mounts, report)
    return bullet_ops + ops + hitbox_ops + dynamics_ops + cockpit_ops + data_ops, report

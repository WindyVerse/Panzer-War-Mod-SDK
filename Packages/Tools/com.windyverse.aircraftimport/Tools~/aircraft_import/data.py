"""Bullets and the five data assets. Fields the build does not own keep their values: assets are updated in
place."""
import uuid

from . import cockpit, templates
from .fields import Array, flatten

CORE = "ShanghaiWindy.Core."


def _write(path, kind, fields, template=None):
    op = {"op": "asset.write", "path": path, "type": kind if "." in kind else CORE + kind, "fields": fields}
    if template:
        op["template"] = template
    return op


def bullets(spec, report):
    ops, assembles = [], {}
    for b in spec.data.get("bullets") or []:
        path = f"Bullets/{b['name']}.asset"
        fields = dict(b.get("fields") or {})
        assemble = f"Bullets/{b['assemble']}.asset"
        shared = {}
        if b.get("comment") is not None:
            fields["comment"] = shared["comment"] = b["comment"]
        ops.append(_write(path, "BulletData", fields, b.get("template") or templates.active().bullet_template))
        shared.update(flatten({"bullets": Array([{"$asset": path}])}))
        ops.append(_write(assemble, "FlightBulletAssemble", shared))
        assembles[b["assemble"]] = assemble
    if assembles:
        report.append(f"bullets: {len(assembles)}")
    return ops, assembles


def _assemble(name, assembles):
    """A bullets[] assemble name, a folder path or a project path."""
    if name in assembles:
        return assembles[name]
    if name.startswith(("Assets/", "Packages/")) or "/" in name:
        return name
    return f"Bullets/{name}.asset"


def _weapons(spec, assembles, mounts):
    weapons = spec.data.get("weapons") or []
    fields = {"flightFireDatas": {"$new": len(weapons)}}
    for i, w in enumerate(weapons):
        points = w.get("firePoints") or []
        entry = {"weaponName": w["weaponName"], "firePoints": Array(points),
                 "mountModules": Array(mounts.get(p, "") for p in points),
                 "bulletAssemble": {"$asset": _assemble(w["assemble"], assembles)},
                 "fmodBulletSound": {"$asset": w["sound"]},
                 "enableConvergence": True, "hasFireCircle": True, "ordnancePaths": Array()}
        fields.update(flatten(entry, f"flightFireDatas.Array.data[{i}]"))
        fields.update({f"flightFireDatas.Array.data[{i}].{k}": v for k, v in (w.get("fields") or {}).items()})
    return fields


def _previous(previous, file):
    objects = previous.get(file, {}).get("objects", {})
    return next((o for k, o in objects.items() if k.startswith("MonoBehaviour/") or "@type" in o), {})


def plan(spec, project, previous, assembles, mounts, report):
    data, name = spec.data, spec.name
    art = {"$asset": f"Art/{spec.model_stem}.prefab"}
    text_path, dynamics_path = f"{name}_FlightTextData.asset", f"{name}_DynamicsData.asset"
    hitbox_path, flight_path, info_path = f"{name}_VehicleHitBox.asset", f"{name}_FlightData.asset", f"{name}.asset"

    text = {"assetName": name}
    text.update(data["arcade"])
    text.update(_weapons(spec, assembles, mounts))
    # The realistic profile is the Profile action's: it writes the profile assets and links them here.
    ops = [_write(text_path, "FlightTextData", text)]

    ops.append(_write(dynamics_path, "DynamicsData", {
        "dynamicsPrefab": {"$asset": f"{spec.short_name}_DynamicsData.prefab"}, "referModel": art}))

    guid = _previous(previous, hitbox_path).get("guid") or str(uuid.uuid4())
    ops.append(_write(hitbox_path, "VehicleHitBox", {
        "guid": guid, "vehicleType": "Aviation", "hitPoints": data.get("hitPoints", 0), "ReferModel": art,
        "HitBoxPrefab": {"$asset": f"{name}_VehicleHitBox.prefab"}}))

    cache = data["cacheData"]
    flight = {"dynamicsData": {"$asset": dynamics_path}, "flightTextData": {"$asset": text_path},
              "vehicleHitBox": {"$asset": hitbox_path}, "cacheData": {"$new": True},
              "cookedLocation": "NextToData", "cookedMeshCompression": "High", "isGenLOD": False,
              "IsConvexCollider": False, "airframeMaterial": {"$asset": templates.active().airframe_material}}
    for key in ("MainCameraFollowTarget", "BotPoint", "FFRefer"):
        flight[f"cacheData.{key}.localPosition"] = cache.get(key) or [0, 0, 0]
    flight["cockpitData"] = {"$asset": cockpit.asset_path(spec)} if cockpit.declared(spec) else None
    # Written only when declared: an SDK from before the field would refuse the key.
    if cockpit.declared(spec, cockpit.BOMB_AIMER):
        flight[cockpit.BOMB_AIMER.field] = {"$asset": cockpit.asset_path(spec, cockpit.BOMB_AIMER)}
    gunners = [p for p in cockpit.gunners(spec) if cockpit.declared(spec, p)]
    if gunners:
        flight["gunnerCockpits"] = {"$new": len(gunners)}
        for i, position in enumerate(gunners):
            flight[f"gunnerCockpits.Array.data[{i}].turretIndex"] = position.settings(spec)["turret"]
            flight[f"gunnerCockpits.Array.data[{i}].cockpitData"] = {"$asset": cockpit.asset_path(spec, position)}
    flight.update(data.get("flightData") or {})
    ops.append(_write(flight_path, "FlightData", flight))

    info = {"vehicleName": name, "isUnlock": True, "type": "Aviation", "cookedDirectory": spec.folder,
            "vehicleInfoVersion": 1}
    info.update(data["info"])
    info["assetGuid"] = info.get("assetGuid") or _previous(previous, info_path).get("assetGuid") or str(uuid.uuid4())
    ops.append(_write(info_path, "VehicleInfo", info))
    report.append(f"data: VehicleInfo assetGuid {info['assetGuid']}")
    return ops

"""The import manifest: texture and model import settings, materials and the transparency parameters."""
import json
import os

from . import templates
from .spec import SpecError

MAT_DATA_TYPE = "ShanghaiWindy.Core.Data.CoreRPMatData"
# eCoreRPShaderType.Transparency: the vehicle shader tiers have no alpha clip.
TRANSPARENCY = 1
TRANSPARENT_PBR = 7


def load_model_info(spec, project):
    path = project.file(f"{spec.folder}/Art/{spec.model_stem}.model.json")
    if not os.path.isfile(path):
        raise SpecError(f"{path} missing: run stage first")
    with open(path, encoding="utf-8-sig") as f:
        info = json.load(f)
    if not info.get("materials"):
        raise SpecError(f"{path}: no materials table")
    info.setdefault("hidden", [])
    return info


def transparent(row):
    return row.get("alphaMode") != "OPAQUE"


def wrap(row, axis):
    values = row.get("wrap")
    return "Clamp" if values and len(values) > axis and values[axis] == "clamp" else "Repeat"


def _wrap_settings(row):
    u, v = wrap(row, 0), wrap(row, 1)
    return {"wrapMode": u} if u == v else {"wrapModeU": u, "wrapModeV": v}


def _grouped(rows, key):
    groups = {}
    for row in rows:
        if row.get(key):
            groups.setdefault(row[key], []).append(row)
    return groups


def data_texture_settings(kind):
    settings = {"textureType": kind, "sRGBTexture": False, "alphaIsTransparency": False}
    if kind == "NormalMap":
        settings.update(convertToNormalmap=False, flipGreenChannel=False)
    return settings


def texture_path(path):
    return path if path.startswith("Packages/") else f"Art/{path}"


def aircraft_path(spec, path):
    return path if path.startswith("Packages/") else f"{spec.folder}/{path}"


def textures(spec, project, rows):
    """One importer op per texture file; a base map shared by an opaque and a cut-out row keeps its alpha."""
    settings = {}
    for key, kind in (("normal", "NormalMap"), ("mask", "Default")):
        for texture, users in _grouped(rows, key).items():
            settings[texture] = {**data_texture_settings(kind),
                                 "wrapModeU": wrap(users[0], 0), "wrapModeV": wrap(users[0], 1)}
    for texture, users in _grouped(rows, "texture").items():
        entry = settings.setdefault(texture, {})
        entry["alphaIsTransparency"] = any(transparent(r) for r in users)
        entry.pop("wrapModeU", None)
        entry.pop("wrapModeV", None)
        entry.update(_wrap_settings(users[0]))
    ops = []
    for texture, values in settings.items():
        path = texture_path(texture)
        if not os.path.isfile(project.file(aircraft_path(spec, path))):
            raise SpecError(f"{path} missing: run stage first")
        ops.append({"op": "importer", "path": path, "set": values})
    return ops


class MaterialTable:
    """Keep every FBX slot, but write one asset and one runtime binding per distinct surface."""

    def __init__(self, rows, directory, describe):
        self.writes = []
        self.bindings = []
        self.remap = {}
        groups = []
        asset_paths = set()
        # A reordered source file must select the same existing .mat and GUID.
        for row in sorted(rows, key=lambda r: r["name"]):
            name = row["name"]
            if name in self.remap:
                raise SpecError(f"duplicate material slot {name!r} in {directory}")
            properties, runtime = describe(row)
            definition = (properties, runtime)
            reference = next((ref for surface, ref in groups if definition == surface), None)
            if reference is None:
                # A kit's material is one shared asset, named after the kit's material, for every slot binding it.
                if row.get("kit"):
                    _, folder, asset = templates.active().kit(row["kit"])
                else:
                    folder, asset = directory, name
                path = f"{folder}/{asset}.mat"
                if path.casefold() in asset_paths:
                    raise SpecError(f"distinct materials resolve to the same asset {path!r}")
                reference = {"$asset": path}
                groups.append((definition, reference))
                asset_paths.add(path.casefold())
                self.writes.append({"op": "asset.write", "path": path, "type": "UnityEngine.Material",
                                    "reapplyMaterialTemplate": True, **properties})
                self.bindings.append((reference, runtime))
            self.remap[name] = reference


def _airframe_surface(row):
    def texture(key):
        return {"$asset": texture_path(row[key])} if row.get(key) else None

    color = row.get("baseColorFactor") or [1, 1, 1, 1]
    masked_transparency = transparent(row) and bool(row.get("mask"))
    chosen = templates.active()
    properties = {"template": chosen.transparent_material if masked_transparency else chosen.material,
                  "textures": {"_BaseMap": texture("texture"),
                               "_BumpMap": texture("normal") or (None if masked_transparency else {"$template": True}),
                               "_MaskMap": texture("mask") or {"$template": True}},
                  "colors": {"_BaseColor": color}}
    if not transparent(row):
        return properties, None
    if masked_transparency:
        return properties, {"coreRPShaderType": TRANSPARENT_PBR}
    smoothness = row.get("smoothness")
    if smoothness is None:
        smoothness = 0.8 if row["name"].startswith("Glass") else 0.2
    return properties, {"coreRPShaderType": TRANSPARENCY, "transparencyMatParam.color": [1, 1, 1, color[3]],
                        "transparencyMatParam.smoothness": smoothness}


def airframe_materials(rows):
    return MaterialTable(rows, "Art/Materials", _airframe_surface)


def transparency(spec, table):
    users = [(ref, runtime) for ref, runtime in table.bindings if runtime]
    fields = {"coreRPMatParams.Array.size": len(users)}
    for i, (reference, runtime) in enumerate(users):
        prefix = f"coreRPMatParams.Array.data[{i}]."
        # Every field of an element: a grown serialized array does not run the C# initializers.
        fields.update({prefix + k: v for k, v in {
            "vehicleCamoflageMatParam.hasMask": False,
            "vehicleCamoflageMatParam.maskTex": None,
            "transparencyMatParam.color": [1, 1, 1, 1],
            "transparencyMatParam.smoothness": 0.0,
            **runtime,
            "customNatParam.customTextureChannels.Array.size": 0,
            "customNatParam.customColorChannel.Array.size": 0,
            "customNatParam.urpMaterialGuid": "",
            "customNatParam.hdrpMaterialGuid": "",
            "reflexSightMatParam.lensColor": [0.12, 0.22, 0.19, 0.025],
            "scopeLensMatParam.lensColor": [0.03, 0.05, 0.06, 0.92],
            "linkedMaterial": reference,
        }.items()})
    return {"op": "asset.write", "path": f"Art/{spec.model_stem}_CoreRPMatData.asset", "type": MAT_DATA_TYPE,
            "fields": fields}


def model(spec, table):
    return {
        "op": "importer", "path": f"Art/{spec.model_file}",
        "set": {"globalScale": 1.0, "useFileScale": True, "importVisibility": True, "importCameras": False,
                "importLights": False, "importBlendShapes": False, "isReadable": True, "addCollider": False,
                "meshCompression": "Off", "animationType": "None", "importAnimation": False,
                "materialImportMode": "ImportStandard"},
        "replaceMaterialRemaps": True,
        "remap": table.remap,
    }


def plan(spec, project):
    rows = load_model_info(spec, project)["materials"]
    table = airframe_materials(rows)
    ops = textures(spec, project, rows) + table.writes + [transparency(spec, table), model(spec, table)]
    return ops, [f"airframe materials: {len(rows)} slots, {len(table.writes)} assets"]

#!/usr/bin/env python3
"""Turn an asset dump of a built aircraft folder back into an aircraft-build/1 manifest for another folder.

Used to prove the executor: apply the manifest, dump the new folder, compare the two dumps."""
import argparse
import fnmatch
import json
import os
import sys

from aircraft_import import templates
from aircraft_import.spec import Project

TEXTURE_TYPES = {0: "Default", 1: "NormalMap", 2: "GUI", 8: "Sprite"}
WRAP = {0: "Repeat", 1: "Clamp", 2: "Mirror", 3: "MirrorOnce"}
PARAMETERS = {1: "Float", 3: "Int", 4: "Bool", 9: "Trigger"}
CONDITIONS = {1: "If", 2: "IfNot", 3: "Greater", 4: "Less", 6: "Equals", 7: "NotEqual"}
CURVE_TYPES = {"Transform": "UnityEngine.Transform", "GameObject": "UnityEngine.GameObject"}
# Pack output, rebuilt by Pack.
SKIPPED = ["*_pre.prefab"]


def reference(text):
    """'node:path#Type[0]' / 'asset:path#Type/name' / '$root/...' strings -> manifest values."""
    if text.startswith("node:"):
        body = text[5:]
        if "#" in body:
            path, component = body.rsplit("#", 1)
            kind, index = component[:-1].split("[")
            return {"$component": [path, kind, int(index)]}
        return {"$node": body}
    if text.startswith("asset:"):
        body = text[6:]
        path, _, sub = body.partition("#")
        result = {"$asset": path[6:] if path.startswith("$root/") else path}
        if sub:
            result["sub"] = sub
        return result
    if text.startswith(("scene:", "<missing")):
        raise ValueError(f"cannot reproduce the reference {text}")
    return text


def fields(dumped):
    return {k: reference(v) if isinstance(v, str) else v for k, v in dumped.items() if not k.startswith("@")
            and not k.endswith("@type")}


def texture(path, entry, source):
    imp = entry["importer"]
    u, v, w = (WRAP[imp[f"m_TextureSettings.m_Wrap{a}"]] for a in "UVW")
    settings = {"textureType": TEXTURE_TYPES[imp["m_TextureType"]], "sRGBTexture": bool(imp["m_sRGBTexture"]),
                "alphaIsTransparency": bool(imp["m_AlphaIsTransparency"])}
    settings.update({"wrapMode": u} if u == v == w else {"wrapModeU": u, "wrapModeV": v})
    return [{"op": "asset.copy", "path": path, "from": f"{source}/{path}"},
            {"op": "importer", "path": path, "set": settings}]


def model(path, entry, source):
    imp = entry["importer"]
    settings = {
        "globalScale": imp["m_GlobalScale"], "useFileScale": imp["m_UseFileScale"],
        "importVisibility": imp["m_ImportVisibility"], "importCameras": imp["m_ImportCameras"],
        "importLights": imp["m_ImportLights"], "importBlendShapes": imp["m_ImportBlendShapes"],
        "isReadable": imp["m_IsReadable"], "addCollider": imp["m_AddColliders"],
        "meshCompression": ["Off", "Low", "Medium", "High"][imp["m_MeshCompression"]],
        "animationType": ["None", "Legacy", "Generic", "Human"][imp["m_AnimationType"]],
        "importAnimation": imp["m_ImportAnimation"],
        "materialImportMode": ["None", "ImportStandard", "ImportViaMaterialDescription"][imp["m_MaterialImportMode"]],
    }
    remap = {}
    for i in range(imp["m_ExternalObjects.Array.size"]):
        prefix = f"m_ExternalObjects.Array.data[{i}]"
        remap[imp[f"{prefix}.first.name"]] = reference(imp[f"{prefix}.second"])
    return [{"op": "asset.copy", "path": path, "from": f"{source}/{path}"},
            {"op": "importer", "path": path, "set": settings, "remap": remap}]


def clip(path, data):
    curves = []
    for key, curve in data["curves"].items():
        node, kind, prop = key.split("|")
        curves.append({"node": node, "type": CURVE_TYPES[kind], "property": prop, "curve": curve})
    if data["events"]:
        raise ValueError(f"{path}: animation events are not supported")
    return {"op": "anim.clip", "path": path, "frameRate": data["frameRate"], "loop": data["loop"], "curves": curves}


def controller(path, objects):
    main = next(o for k, o in objects.items() if k.startswith("AnimatorController/"))
    machines = [o for k, o in objects.items() if k.startswith("AnimatorStateMachine/")]
    if len(machines) != 1 or main["m_AnimatorLayers.Array.size"] != 1:
        raise ValueError(f"{path}: one layer with one state machine is supported")
    machine = machines[0]

    def lookup(ref):
        return objects[ref.split("#", 1)[1]]

    parameters = [{"name": main[f"m_AnimatorParameters.Array.data[{i}].m_Name"],
                   "type": PARAMETERS[main[f"m_AnimatorParameters.Array.data[{i}].m_Type"]]}
                  for i in range(main["m_AnimatorParameters.Array.size"])]
    states, transitions = [], []
    for i in range(machine["m_ChildStates.Array.size"]):
        prefix = f"m_ChildStates.Array.data[{i}]"
        state = lookup(machine[f"{prefix}.m_State"])
        item = {"name": state["m_Name"], "position": machine[f"{prefix}.m_Position"][:2], "speed": state["m_Speed"]}
        if state["m_Motion"]:
            item["motion"] = reference(state["m_Motion"])
        states.append(item)
        for j in range(state["m_Transitions.Array.size"]):
            t = lookup(state[f"m_Transitions.Array.data[{j}]"])
            conditions = [{"mode": CONDITIONS[t[f"m_Conditions.Array.data[{c}].m_ConditionMode"]],
                           "parameter": t[f"m_Conditions.Array.data[{c}].m_ConditionEvent"],
                           "threshold": t[f"m_Conditions.Array.data[{c}].m_EventTreshold"]}
                          for c in range(t["m_Conditions.Array.size"])]
            transitions.append({"from": state["m_Name"], "to": lookup(t["m_DstState"])["m_Name"],
                                "conditions": conditions, "hasExitTime": t["m_HasExitTime"],
                                "exitTime": t["m_ExitTime"], "duration": t["m_TransitionDuration"],
                                "hasFixedDuration": t["m_HasFixedDuration"]})
    return {"op": "anim.controller", "path": path, "ifMissing": False, "parameters": parameters, "states": states,
            "defaultState": lookup(machine["m_DefaultState"])["m_Name"], "transitions": transitions}


def prefab(path, nodes):
    tree = {}
    for node_path, data in nodes.items():
        node = {"name": node_path.rsplit("/", 1)[-1].split("~")[0] if node_path != "." else "", "active": data["active"],
                "layer": data["layer"], "tag": data["tag"], "staticFlags": data["static"],
                "components": [{"type": c["type"], "fields": fields(c["fields"])} for c in data["components"]],
                "children": []}
        if "instance" in data:
            node["instance"] = reference(data["instance"])
        tree[node_path] = node
        if node_path != ".":
            parent = node_path.rsplit("/", 1)[0] if "/" in node_path else "."
            tree[parent]["children"].append(node)
    return {"op": "prefab", "path": path, "root": tree["."]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dump")
    parser.add_argument("root", help="asset folder the manifest writes to")
    parser.add_argument("out")
    parser.add_argument("--project", help="the Unity project root writes into (its templates.json set gives the "
                                          "material template); found from the working directory when left out")
    args = parser.parse_args()
    project = Project(args.project) if args.project else Project.find(os.getcwd(), args.root)
    material_template = templates.use(project).material
    with open(args.dump, encoding="utf-8") as f:
        dump = json.load(f)
    source = dump["root"]
    copies, materials, models, meshes, clips, controllers, prefabs, data = [], [], [], [], [], [], [], []
    for path, entry in dump["files"].items():
        if any(fnmatch.fnmatch(path, s) for s in SKIPPED):
            continue
        if "importer" in entry:
            if path.lower().endswith(".fbx"):
                models += model(path, entry, source)
            else:
                copies += texture(path, entry, source)
        elif "sha256" in entry:
            copies.append({"op": "asset.copy", "path": path, "from": f"{source}/{path}"})
        elif "nodes" in entry:
            prefabs.append(prefab(path, entry["nodes"]))
        elif path.endswith(".controller"):
            controllers.append(controller(path, entry["objects"]))
        else:
            if len(entry["objects"]) != 1:
                raise ValueError(f"{path}: {len(entry['objects'])} objects in one asset are not supported")
            key, obj = next(iter(entry["objects"].items()))
            if key.startswith("Mesh/"):
                meshes.append({"op": "mesh.write", "path": path, "vertices": obj["vertices"],
                               "subMeshes": obj["subMeshes"], "normals": obj["normals"], "uv": obj["uv"]})
            elif key.startswith("AnimationClip/"):
                clips.append(clip(path, obj))
            elif key.startswith("Material/"):
                materials.append({"op": "asset.write", "path": path, "type": obj["@type"],
                                  "template": material_template, "fields": fields(obj)})
            else:
                data.append({"op": "asset.write", "path": path, "type": obj["@type"], "fields": fields(obj)})
    # A prefab that nests another comes after it.
    def depends(op):
        return any(p["path"] in json.dumps(op["root"]) for p in prefabs if p is not op)

    prefabs.sort(key=depends)
    ops = copies + materials + models + meshes + clips + controllers + prefabs + data
    manifest = {"format": "aircraft-build/1", "requires": {"executor": 1},
                "generator": {"name": "dump_to_manifest", "source": source}, "root": args.root, "ops": ops}
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, separators=(",", ":"))
    counts = {}
    for op in ops:
        counts[op["op"]] = counts.get(op["op"], 0) + 1
    print(f"{len(ops)} ops {counts} -> {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

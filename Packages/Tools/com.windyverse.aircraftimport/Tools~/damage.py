"""Aircraft damage model: skin shells and internal modules from the visual mesh.

blender -b --factory-startup -P damage.py -- <vehicle>.damage.json <out.build.json>

<vehicle>.damage.json sits next to <vehicle>.aircraft.json. The output (aircraft-damage/1) is what the editor
action AircraftDamage.Apply reads: every vertex is in the aircraft's Unity frame (x right, y up, z forward).
The run also scores the result with rays against the visual skin and prints the scores."""
import json
import math
import os
import random
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

config_path, out_path = sys.argv[sys.argv.index("--") + 1:]
config = json.load(open(config_path, encoding="utf-8"))
folder = os.path.dirname(os.path.abspath(config_path))
spec = json.load(open(os.path.join(folder, config["spec"]), encoding="utf-8"))
problems = []

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=os.path.join(folder, config["model"]))
objects = {o.name: o for o in bpy.context.scene.objects}


def world_matrix(o):
    # Hidden collision nodes are not evaluated by Blender, so matrix_world stays stale for them.
    if o.parent is None:
        return o.matrix_basis.copy()
    return world_matrix(o.parent) @ o.matrix_parent_inverse @ o.matrix_basis


def world_tris(o):
    m = world_matrix(o)
    o.data.calc_loop_triangles()
    return [m @ p.co for p in o.data.vertices], [tuple(t.vertices) for t in o.data.loop_triangles]


def without_wires(v, t, min_width):
    """Drops loose parts that are thin in two directions (aerial wires, barrels)."""
    key = [tuple(round(c, 4) for c in p) for p in v]
    root = {}

    def find(k):
        while root.setdefault(k, k) != k:
            root[k] = root[root[k]]
            k = root[k]
        return k

    for a, b, c in t:
        root[find(key[b])] = find(key[a])
        root[find(key[c])] = find(key[a])
    parts = {}
    for tri in t:
        parts.setdefault(find(key[tri[0]]), []).append(tri)
    kept = []
    for tris in parts.values():
        pts = np.array([v[i] for i in {i for x in tris for i in x}])
        axes = np.linalg.svd(pts - pts.mean(0), full_matrices=False)[2]
        extents = sorted(np.ptp((pts - pts.mean(0)) @ axes.T, axis=0))
        if len(extents) == 3 and extents[1] >= min_width:
            kept += tris
    used = sorted({i for x in kept for i in x})
    remap = {old: new for new, old in enumerate(used)}
    return [v[i] for i in used], [tuple(remap[i] for i in x) for x in kept]


def join(parts):
    verts, tris = [], []
    for v, t in parts:
        base = len(verts)
        verts += v
        tris += [tuple(i + base for i in x) for x in t]
    return verts, tris


SKIN = {}


def skin(chunk):
    """Visual triangles of a chunk; its collision pieces when the model has no visual mesh for it."""
    if chunk not in SKIN:
        o = objects.get(chunk)
        v, t = ([], [])
        if o is not None and o.type == "MESH":
            v, t = without_wires(*world_tris(o), config["shell"]["minWidth"])
        if not t:
            v, t = join([world_tris(c) for n, c in objects.items() if n.startswith(chunk + "__col_")])
        for box in config["shell"].get("cut", {}).get(chunk, []):
            lo, hi = il2_box(box)
            kept = [x for x in t if not all(lo[i] <= sum(v[k][i] for k in x) / 3 <= hi[i] for i in range(3))]
            used = sorted({i for x in kept for i in x})
            remap = {old: new for new, old in enumerate(used)}
            v, t = [v[i] for i in used], [tuple(remap[i] for i in x) for x in kept]
        SKIN[chunk] = (v, t)
    return SKIN[chunk]


def il2_point(a):
    """IL-2 body frame (x forward, y left, z up) -> Blender world."""
    return Vector((a[1], -a[0], a[2]))


def il2_box(box):
    c, s = box["center"], box["size"]
    p = [il2_point([c[i] + sign * s[i] / 2 for i in range(3)]) for sign in (-1, 1)]
    return ([min(p[0][i], p[1][i]) for i in range(3)], [max(p[0][i], p[1][i]) for i in range(3)])


def clip_points(v, t, axis, lo, hi):
    """Surface vertices of the triangles clipped to lo <= p[axis] <= hi."""
    out = []
    for tri in t:
        poly = [v[i] for i in tri]
        for bound, sign in ((lo, 1), (hi, -1)):
            clipped = []
            for i, a in enumerate(poly):
                b = poly[(i + 1) % len(poly)]
                da, db = sign * (a[axis] - bound), sign * (b[axis] - bound)
                if da >= 0:
                    clipped.append(a)
                if da * db < 0:
                    clipped.append(a.lerp(b, da / (da - db)))
            poly = clipped
            if not poly:
                break
        out += poly
    return out


def hull(points, max_tris):
    """Convex hull with at most max_tris triangles (farthest-point sampling when over budget)."""
    bm = bmesh.new()
    for p in points:
        bm.verts.new(p)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.005)
    if len(bm.verts) < 4:
        bm.free()
        return None
    res = bmesh.ops.convex_hull(bm, input=bm.verts)
    junk = {g for g in res["geom_interior"] + res["geom_unused"] if isinstance(g, bmesh.types.BMVert) and g.is_valid}
    bmesh.ops.delete(bm, geom=list(junk), context="VERTS")
    budget = max_tris // 2 + 2
    if len(bm.verts) > budget:
        pts = [v.co.copy() for v in bm.verts]
        mid = sum(pts, Vector()) / len(pts)
        chosen = [max(pts, key=lambda p: (p - mid).length_squared)]
        gap = [(p - chosen[0]).length_squared for p in pts]
        while len(chosen) < budget:
            i = max(range(len(pts)), key=gap.__getitem__)
            chosen.append(pts[i])
            gap = [min(g, (p - pts[i]).length_squared) for g, p in zip(gap, pts)]
        bm.free()
        return hull(chosen, max_tris)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.verts.index_update()
    verts, tris = [v.co.copy() for v in bm.verts], [tuple(v.index for v in f.verts) for f in bm.faces]
    bm.free()
    # recalc_face_normals sometimes turns a whole hull inside out; a collider ray only hits front faces.
    mid = sum(verts, Vector()) / len(verts)
    tris = [(a, c, b) if (verts[b] - verts[a]).cross(verts[c] - verts[a]).dot(verts[a] - mid) < 0 else (a, b, c)
            for a, b, c in tris]
    return (verts, tris) if tris else None


def longest_axis(v):
    size = [max(p[i] for p in v) - min(p[i] for p in v) for i in range(3)]
    return size.index(max(size))


def sliced_hulls(chunk, slices, max_tris):
    v, t = skin(chunk)
    if not t:
        return []
    axis = longest_axis(v)
    lo, hi = min(p[axis] for p in v), max(p[axis] for p in v)
    out, bounds = [], [lo + (hi - lo) * i / slices for i in range(slices + 1)]
    for a, b in zip(bounds, bounds[1:]):
        h = hull(clip_points(v, t, axis, a, b), max_tris)
        if h:
            out.append(h)
    return out


def inside_convex(piece, p, slack=0.02):
    """Face planes are turned away from the centre, so the test does not depend on the winding."""
    v, t = piece
    mid = sum(v, Vector()) / len(v)
    for a, b, c in t:
        n = (v[b] - v[a]).cross(v[c] - v[a])
        if n.length < 1e-7:
            continue
        n.normalize()
        if n.dot(v[a] - mid) < 0:
            n.negate()
        if n.dot(p - v[a]) > slack:
            return False
    return True


def merge_slices(pieces, axis, bounds):
    """One mesh from the slice hulls without the end faces between neighbours, so a ray along the part meets
    the skin only. A Boolean union drops whole slices on some parts, so the faces are removed directly."""
    inner = bounds[1:-1]
    kept = []
    for n, (v, t) in enumerate(pieces):
        tris = []
        for a, b, c in t:
            normal = (v[b] - v[a]).cross(v[c] - v[a]).normalized()
            along = [v[i][axis] for i in (a, b, c)]
            if abs(normal[axis]) > 0.99 and any(all(abs(x - w) < 0.01 for x in along) for w in inner):
                # Only a face the neighbouring slice covers is inside; a step between two sections stays.
                if any(all(inside_convex(other, v[i]) for i in (a, b, c))
                       for m, other in enumerate(pieces) if m != n):
                    continue
            tris.append((a, b, c))
        kept.append((v, tris))
    v, t = join(kept)
    used = sorted({i for x in t for i in x})
    remap = {old: new for new, old in enumerate(used)}
    return [v[i] for i in used], [tuple(remap[i] for i in x) for x in t]


def shrink(points, factors):
    mid = sum(points, Vector()) / len(points)
    return [Vector([mid[i] + (p[i] - mid[i]) * factors[i] for i in range(3)]) for p in points]


def module_points(chunk, shape):
    """The points whose hull is the module. Every module is one convex piece, so a ray meets it twice at most."""
    v, t = skin(chunk)
    mode = shape["mode"]
    if mode == "spar":
        # A spar: the chord band of two end sections, so it follows sweep and taper. Chord is fore-aft
        # (Blender y, leading edge at the low end); the span is x, or z for a fin.
        span, chord = "xyz".index(shape.get("span", "x")), 1
        thick = 3 - span - chord
        lo, hi = min(p[span] for p in v), max(p[span] for p in v)
        points = []
        for a, b in shape.get("sections", [[0.0, 0.15], [0.75, 0.9]]):
            section = clip_points(v, t, span, lo + (hi - lo) * a, lo + (hi - lo) * b)
            c0, c1 = min(p[chord] for p in section), max(p[chord] for p in section)
            near, far = shape["band"]
            for p in section:
                q = p.copy()
                q[chord] = min(c0 + (c1 - c0) * far, max(c0 + (c1 - c0) * near, q[chord]))
                points.append(q)
        factors = [1.0, 1.0, 1.0]
        factors[thick] = shape.get("thickness", 0.8)
        return shrink(points, factors)
    if mode == "core":
        long = longest_axis(v)
        factors = [shape["scale"]] * 3
        factors[long] = shape.get("length", 0.95)
        return shrink(v, factors)
    if mode == "fill":
        return shrink(v, [shape["scale"]] * 3)
    raise ValueError(f"{chunk}: unknown module mode {mode}")


def box_piece(box):
    lo, hi = il2_box(box)
    return hull([Vector((x, y, z)) for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])], 12)


def line_piece(line):
    """A cable or tube: a square bar between two IL-2 body points."""
    a, b = il2_point(line["from"]), il2_point(line["to"])
    side = (b - a).normalized().orthogonal().normalized()
    up = (b - a).normalized().cross(side)
    half = line["width"] / 2
    return hull([p + side * (half * x) + up * (half * y) for p in (a, b) for x in (-1, 1) for y in (-1, 1)], 12)


def unity(piece):
    """Blender world -> the aircraft's Unity frame. The map mirrors, so the winding flips."""
    return {"vertices": [[round(-p.x, 5), round(p.z, 5), round(-p.y, 5)] for p in piece[0]],
            "triangles": [i for a, b, c in piece[1] for i in (a, c, b)]}


# Shells.
shell_cfg = config["shell"]
modules_by_chunk = {m["chunk"]: m for m in spec["modules"]}
# A fitted module may own a visible surface with no collision fragments.
# Include that surface in both the generated shells and the reference silhouette.
for entry in config["modules"]:
    if not entry.get("visualChunk"):
        continue
    chunk = entry["visualChunk"]
    if not entry.get("name") or entry.get("of") != chunk or not chunk.endswith("_D0"):
        raise ValueError(f"{chunk}: visualChunk needs a named module fitted to the same intact mesh")
    if chunk in modules_by_chunk:
        raise ValueError(f"{chunk}: duplicate shell owner")
    modules_by_chunk[chunk] = entry
shells, slices_all, shell_pieces = [], [], []
for chunk, m in modules_by_chunk.items():
    if not m.get("shell", True) or chunk in shell_cfg.get("keep", []):
        continue
    part = shell_cfg.get("parts", {}).get(chunk, {})
    pieces = sliced_hulls(chunk, part.get("slices", shell_cfg["slices"]), part.get("maxTris", shell_cfg["maxTris"]))
    if not pieces:
        problems.append(f"{chunk}: no geometry for a shell")
        continue
    slices_all += pieces
    v = skin(chunk)[0]
    axis = longest_axis(v)
    count = part.get("slices", shell_cfg["slices"])
    lo, hi = min(p[axis] for p in v), max(p[axis] for p in v)
    merged = merge_slices(pieces, axis, [lo + (hi - lo) * i / count for i in range(count + 1)])
    shell_pieces.append(merged)
    shells.append({"name": chunk[:-3] if chunk.endswith("_D0") else chunk,
                   "armor": m.get("armor", 1), **unity(merged)})
for plate in config.get("plates", []):
    piece = box_piece(plate)
    shell_pieces.append(piece)
    shells.append({"name": plate["name"], "armor": plate["armor"], **unity(piece)})

# Modules.
EXTRA = ("type", "hp", "armor", "control", "weapon")
modules, module_pieces = [], []
for entry in config["modules"]:
    if "of" in entry:
        # A new module shaped from a part's geometry.
        piece = hull(module_points(entry["of"], entry), entry.get("maxTris", 64))
        item = {"name": entry["name"]}
        item.update({k: entry[k] for k in EXTRA if k in entry})
    elif "chunk" in entry:
        chunk = entry["chunk"]
        if chunk not in modules_by_chunk:
            problems.append(f"{chunk}: the spec has no module for it")
            continue
        piece = hull(module_points(chunk, entry), entry.get("maxTris", 64))
        name = chunk[:-3] if chunk.endswith("_D0") else chunk
        item = {"name": name}
    else:
        piece = line_piece(entry) if "from" in entry else box_piece(entry)
        item = {"name": entry["name"]}
        item.update({k: entry[k] for k in EXTRA if k in entry})
    if piece is None:
        problems.append(f"{entry.get('name', entry.get('chunk'))}: no module geometry")
        continue
    module_pieces.append((item["name"], piece))
    modules.append({**item, **unity(piece)})


# Scores.
random.seed(1)
plates = shell_pieces[len(shells) - len(config.get("plates", [])):]
outside = {}
for name, (v, t) in module_pieces:
    samples = []
    for a, b, c in t:
        for _ in range(12):
            r, s = random.random(), random.random()
            if r + s > 1:
                r, s = 1 - r, 1 - s
            samples.append(v[a] + (v[b] - v[a]) * r + (v[c] - v[a]) * s)
    miss = sum(1 for p in samples if not any(inside_convex(h, p) for h in slices_all))
    outside[name] = round(100 * miss / len(samples), 1)

kept_chunks = [c for c, m in modules_by_chunk.items() if m.get("shell", True) and c not in shell_cfg.get("keep", [])]
visual = join([skin(c) for c in kept_chunks])
skin_tree = BVHTree.FromPolygons(visual[0], visual[1])
lo = Vector([min(p[i] for p in visual[0]) for i in range(3)])
hi = Vector([max(p[i] for p in visual[0]) for i in range(3)])
rays = []
while len(rays) < 60000:
    d = Vector((random.gauss(0, 1), random.gauss(0, 1), random.gauss(0, 1))).normalized()
    a = d.orthogonal().normalized()
    b = d.cross(a)
    target = Vector([random.uniform(lo[i], hi[i]) for i in range(3)])
    target += a * random.uniform(-0.2, 0.2) + b * random.uniform(-0.2, 0.2)
    rays.append((target - d * (hi - lo).length, d))


def score(pieces):
    verts, tris = join(pieces)
    tree = BVHTree.FromPolygons(verts, tris)
    seen = missed = extra = 0
    for o, d in rays:
        on_skin = skin_tree.ray_cast(o, d)[0] is not None
        hit = tree.ray_cast(o, d)[0] is not None
        if on_skin:
            seen += 1
            missed += not hit
        else:
            extra += hit
    return {"missed_pct": round(100 * missed / seen, 2), "false_pct": round(100 * extra / seen, 2),
            "tris": len(tris)}


scores = {"shells": score(shell_pieces), "shells_and_modules": score(shell_pieces + [p for _, p in module_pieces]),
          "module_surface_outside_shell_pct": outside}
vehicle = spec["folder"].rstrip("/")
build = {
    "format": "aircraft-damage/1",
    "hitBoxPrefab": f"{vehicle}/{spec['vehicleName']}_VehicleHitBox.prefab",
    "meshFolder": f"{vehicle}/Damage",
    "flightTextData": f"{vehicle}/{spec['vehicleName']}_FlightTextData.asset",
    "shells": shells,
    "modules": modules,
}
os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(build, f, separators=(",", ":"))
for line in problems:
    print("PROBLEM", line)
inward = 0
for v, t in slices_all + [p for _, p in module_pieces]:
    mid = sum(v, Vector()) / len(v)
    for a, b, c in t:
        n = (v[b] - v[a]).cross(v[c] - v[a])
        inward += n.length > 1e-5 and n.normalized().dot(v[a] - mid) < -0.002
if inward:
    problems.append(f"{inward} hull triangles face inward")
    print("PROBLEM", problems[-1])
print("SCORES", json.dumps(scores))
print(f"WROTE {len(shells)} shells, {len(modules)} modules -> {out_path}")

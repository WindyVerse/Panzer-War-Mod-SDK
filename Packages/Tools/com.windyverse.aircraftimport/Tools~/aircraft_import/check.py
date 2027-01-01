"""What the spec body and the model have to satisfy before anything is built."""
import os
import re

from . import mathx
from .dynamics import HINGES
from .gear import AXIS_NAMES, EASES, LEGS, SECONDS
from .tree import COLLISION_TAG

SURFACE_GROUPS = ["WingCenter", "WingOuter", "HStab", "VStab"]
# FlightTextData field of the aircraft category (eFlightCausualType).
CATEGORY_FIELD = "causalData.flightCausualType"
# FlightTextData field of what enemy radars see (m2); 0 is old data the runtime fills.
RADAR_CROSS_SECTION_FIELD = "radarCrossSection"
# AeroGearSolver: the struts' travel past the rest position (m), DefaultCompressionMain x (DefaultTravelRatio - 1).
STRUT_TRAVEL_PAST_REST = 0.15

# A dict is an object's keys; a (child,) tuple is an array of that object; None takes any value.
# "fields"-like tables (arcade, info, flightData, fields) are checked by the executor.


def _keys(text, **children):
    return {**{k: None for k in text.split()}, **children}


CHUNK = _keys("chunk angle axis ease window")
SPEC = _keys(
    "schema vehicleName folder group frame inactive cg hitPoints arcade info flightData",
    source=_keys("kind type export reference model textures modelInfo parameters powertrain gear flightModel contacts controls damage engines paint"),
    points=(_keys("name at hook"),),
    gear=_keys("rest", legs=(_keys("leg seconds wheels deployed retracted ease window steer", chunks=(CHUNK,),
                                   strut=_keys("node axis")),)),
    wingFold=(_keys("chunk axis folding spreading"),),
    canopy=(_keys("chunk slide turn window hitBoxes"),),
    airBrake=_keys("opensFlaps", parts=(_keys("chunk slide turn window"),)),
    surfaces=(_keys("name chunk group max te"),),
    wings=(_keys("name pos rot scale surface"),),
    fuselage=_keys("center size"),
    engines=(_keys("pivot fastProp sound thrustCurve fields"),),
    modules=(_keys("chunk name type hp armor driver engine controlsUnlinkedEngines shell oilFire fuelTankIndex "
                   "oilEngineIndex governorEngineIndex il2Part stateChunks"),),
    extraModules=(_keys("name type hp armor center size oilFire fuelTankIndex oilEngineIndex governorEngineIndex il2Part "
                        "engine controlsUnlinkedEngines"),),
    cacheData=_keys("MainCameraFollowTarget BotPoint FFRefer"),
    bullets=(_keys("name assemble comment template fields"),),
    weapons=(_keys("weaponName assemble sound firePoints fields"),),
    cockpit=_keys("kind export eye aimEye upEye worldNear aimWorldNear hide initialVisibility needles switches night pressureModels "
                  "materialOffsets controls guns"),
    bombAimer=_keys("kind export eye aimEye worldNear aimWorldNear hide initialVisibility needles switches night pressureModels "
                    "materialOffsets"),
    gunners=(_keys("name turret kind export eye eyeNode worldNear hide initialVisibility needles switches night pressureModels "
                   "materialOffsets"),),
)


def unknown(value, shape=SPEC, path=""):
    """Paths of keys the shape does not name; wrong value types are left to the other checks."""
    if isinstance(shape, tuple):
        if not isinstance(value, list):
            return []
        return [p for i, item in enumerate(value) for p in unknown(item, shape[0], f"{path}[{i}]")]
    if shape is None or not isinstance(value, dict):
        return []
    result = []
    for key, item in value.items():
        where = f"{path}.{key}" if path else key
        if key not in shape:
            result.append(where)
        else:
            result += unknown(item, shape[key], where)
    return result


def _vector(problems, label, value):
    if not isinstance(value, list) or len(value) != 3:
        problems.append(f"{label} must be [x, y, z]")


def _unique(problems, label, items, key="name"):
    seen = set()
    for item in items:
        name = item.get(key)
        if not name or name in seen:
            problems.append(f"{label}: name '{name}' missing or used twice")
        seen.add(name)


def _timing(problems, label, ease, window, *, joint=False):
    if isinstance(ease, list):
        if (len(ease) < 2 or any(type(v) not in (int, float) or not 0 <= v <= 1 for v in ease)
                or ease[0] != 0 or (max(ease) if joint else ease[-1]) != 1):
            end = "reaching" if joint else "ending at"
            problems.append(f"{label}: sampled ease needs fractions in [0, 1], starting at 0 and {end} 1")
    elif not isinstance(ease, str) or ease not in EASES:
        problems.append(f"{label}: ease must be linear, cosine or an array of equally spaced samples")
    if window is not None and (not isinstance(window, list) or len(window) != 2
                               or any(type(v) not in (int, float) for v in window)
                               or not 0 <= window[0] < window[1] <= 1):
        problems.append(f"{label}: window is [start, end] inside 0..1")


def _gear(problems, gear):
    if gear.get("rest", "up") not in ("up", "down"):
        problems.append("gear.rest must be up or down")
    legs = gear.get("legs") or []
    _unique(problems, "gear.legs", legs, "leg")
    for leg in legs:
        label = f"gear.{leg.get('leg')}"
        if leg.get("leg") not in LEGS:
            problems.append(f"{label}: leg is L, R or C")
        _vector(problems, f"{label}.deployed", leg.get("deployed"))
        _vector(problems, f"{label}.retracted", leg.get("retracted"))
        if leg.get("seconds", SECONDS) <= 0:
            problems.append(f"{label}: seconds must be positive")
        if not leg.get("wheels"):
            problems.append(f"{label}: wheels names no wheel node")
        strut = leg.get("strut")
        if strut is not None and (not strut.get("node") or strut.get("axis") not in AXIS_NAMES):
            problems.append(f"{label}: strut is a node and the axis of it that points up the leg ({' '.join(AXIS_NAMES)})")
        chunks = leg.get("chunks") or []
        if not chunks:
            problems.append(f"{label}: no chunks")
        elif sum(c.get("axis") is None for c in chunks) > 3:
            problems.append(f"{label}: at most 3 chunks without a fixed axis (the search tries 6^n axes)")
        ease = leg.get("ease", "linear")
        _timing(problems, label, ease, leg.get("window"))
        for c in chunks:
            if not c.get("chunk"):
                problems.append(f"{label}: chunk name missing")
            if "angle" not in c:
                problems.append(f"{label}.{c.get('chunk')}: angle missing")
            if c.get("axis") is not None and c["axis"] not in AXIS_NAMES:
                problems.append(f"{label}.{c.get('chunk')}: axis must be one of {' '.join(AXIS_NAMES)}")
            if c.get("ease") is not None or c.get("window") is not None:
                _timing(problems, f"{label}.{c.get('chunk')}", c.get("ease", ease), c.get("window"), joint=True)


def _fold_curve(problems, label, curve):
    if (not isinstance(curve, list) or len(curve) < 2
            or any(not isinstance(k, list) or len(k) != 2 or any(type(v) not in (int, float) for v in k) for k in curve)):
        problems.append(f"{label} is [position, degrees] keys, at least two")
        return
    positions = [k[0] for k in curve]
    if positions[0] < 0 or positions[-1] > 1 or any(a >= b for a, b in zip(positions, positions[1:])):
        problems.append(f"{label}: positions rise inside 0 (spread) .. 1 (folded)")
    if curve[0][1] != 0:
        problems.append(f"{label}: the first key is the spread wing, 0 degrees")


def _wing_fold(problems, panels):
    _unique(problems, "wingFold", panels, "chunk")
    for panel in panels:
        label = f"wingFold.{panel.get('chunk')}"
        if panel.get("axis") not in AXIS_NAMES:
            problems.append(f"{label}: axis must be one of {' '.join(AXIS_NAMES)}")
        before = len(problems)
        _fold_curve(problems, f"{label}.folding", panel.get("folding"))
        _fold_curve(problems, f"{label}.spreading", panel.get("spreading"))
        if len(problems) == before and panel["folding"][-1][1] != panel["spreading"][-1][1]:
            problems.append(f"{label}: folding and spreading end at different angles")


def _canopy(problems, parts):
    _unique(problems, "canopy", parts, "chunk")
    for part in parts:
        label = f"canopy.{part.get('chunk')}"
        for key in ("slide", "turn"):
            if part.get(key) is not None:
                _vector(problems, f"{label}.{key}", part[key])
        window = part.get("window")
        if window is not None and (not isinstance(window, list) or len(window) != 2 or
                                   not all(isinstance(v, (int, float)) for v in window) or
                                   not 0 <= window[0] < window[1] <= 1):
            problems.append(f"{label}: window is [start, end] inside 0 (closed) .. 1 (open)")
        hit_boxes = part.get("hitBoxes")
        if hit_boxes is not None and (not isinstance(hit_boxes, list) or
                                      not all(isinstance(n, str) and n for n in hit_boxes)):
            problems.append(f"{label}: hitBoxes is a list of hit box / module names")


def _air_brake(problems, brake):
    if not isinstance(brake, dict):
        problems.append("airBrake must be an object {parts, opensFlaps}")
        return
    if brake.get("opensFlaps") is not None and not isinstance(brake["opensFlaps"], bool):
        problems.append("airBrake.opensFlaps is true or false")
    parts = brake.get("parts") or []
    _unique(problems, "airBrake", parts, "chunk")
    for part in parts:
        label = f"airBrake.{part.get('chunk')}"
        for key in ("slide", "turn"):
            if part.get(key) is not None:
                _vector(problems, f"{label}.{key}", part[key])
        window = part.get("window")
        if window is not None and (not isinstance(window, list) or len(window) != 2 or
                                   not all(isinstance(v, (int, float)) for v in window) or
                                   not 0 <= window[0] < window[1] <= 1):
            problems.append(f"{label}: window is [start, end] inside 0 (closed) .. 1 (open)")


def _engine_link(problems, label, m):
    """Pack's rule for an engine module: one engine link (engine) or controlsUnlinkedEngines (it then controls every
    engine no other module links), not both; the flag only on Engine modules."""
    flag = m.get("controlsUnlinkedEngines")
    if flag is not None and not isinstance(flag, bool):
        problems.append(f"{label}: controlsUnlinkedEngines is true or false")
        return
    if m.get("type") != "Engine":
        if flag:
            problems.append(f"{label}: controlsUnlinkedEngines is for Engine modules")
        return
    linked = m.get("engine", -1) >= 0
    if linked and flag:
        problems.append(f"{label}: an engine link or controlsUnlinkedEngines, not both")
    elif not linked and not flag:
        problems.append(f"{label}: an Engine module needs an engine link (engine) or controlsUnlinkedEngines")


def _state_chunks(problems, label, chunks):
    """Explicit names for visual levels whose stem differs from the module's part."""
    if not isinstance(chunks, dict) or not chunks:
        problems.append(f"{label}: expected a nonempty object mapping D1..D9 to model nodes")
        return
    for level, node in chunks.items():
        names = node if level == "D0" and isinstance(node, list) else [node]
        if (not re.fullmatch(r"D[0-9]", level) or not names
                or any(not isinstance(n, str) or not n.endswith("_" + level) for n in names)
                or len(set(names)) != len(names)):
            problems.append(f"{label}.{level}: expected a D0..D9 key and a node of that level")
    if "D0" in chunks and len(chunks) == 1:
        problems.append(f"{label}: an additional intact renderer needs a replacement level")


def _modules(problems, data, linked):
    names, drivers = set(), 0
    owners = set()
    for m in data.get("modules") or []:
        if not m.get("chunk"):
            problems.append("modules: chunk missing")
            continue
        name = m.get("name") or m["chunk"].replace("_D0", "")
        owners.add(m["chunk"])
        if "stateChunks" in m:
            _state_chunks(problems, f"modules.{name}.stateChunks", m["stateChunks"])
        if m.get("il2Part") and m["il2Part"] != "none":
            owners.add(m["il2Part"] + "_D0")
        if name in names:
            problems.append(f"modules: {name} twice")
        names.add(name)
        if not m.get("type"):
            problems.append(f"modules.{name}: type missing")
        if m.get("hp", 0) <= 0:
            problems.append(f"modules.{name}: hp must be positive")
        if m.get("engine", -1) >= len(data.get("engines") or []):
            problems.append(f"modules.{name}: engine {m['engine']} is not in engines")
        drivers += bool(m.get("driver"))
    for m in data.get("extraModules") or []:
        name = m.get("name")
        if not name or name in names:
            problems.append(f"extraModules: name {name} missing or taken")
        names.add(name)
        if not m.get("type"):
            problems.append(f"extraModules.{name}: type missing")
        if m.get("hp", 0) <= 0:
            problems.append(f"extraModules.{name}: hp must be positive")
        if m.get("engine", -1) >= len(data.get("engines") or []):
            problems.append(f"extraModules.{name}: engine {m['engine']} is not in engines")
        _vector(problems, f"extraModules.{name}.center", m.get("center"))
        _vector(problems, f"extraModules.{name}.size", m.get("size"))
    for m in linked:
        # A damage-tool module with link keys: new there, so its links are not also in the spec.
        name = m.get("name")
        visual = m.get("visualChunk")
        if visual:
            if not isinstance(visual, str) or not visual.endswith("_D0") or visual != m.get("of"):
                problems.append(f"damage modules.{name}: visualChunk must match the intact 'of' mesh")
            elif visual in owners:
                problems.append(f"damage modules.{name}: duplicate visual owner for {visual}")
            else:
                owners.add(visual)
        if not name or m.get("chunk"):
            problems.append(f"damage modules: link keys only on named modules the damage tool adds ({name or m.get('chunk')})")
            continue
        if name in names:
            problems.append(f"damage modules.{name}: also in the spec; define a module in one place")
        names.add(name)
        if not m.get("type") or m.get("hp", 0) <= 0:
            problems.append(f"damage modules.{name}: type and a positive hp needed")
        if m.get("engine", -1) >= len(data.get("engines") or []):
            problems.append(f"damage modules.{name}: engine {m['engine']} is not in engines")
    kinds = (("modules", data.get("modules")), ("extraModules", data.get("extraModules")), ("damage modules", linked))
    for kind, modules in kinds:
        for m in modules or []:
            index = m.get("fuelTankIndex")
            if index is None:
                continue
            name = m.get("name") or (m.get("chunk") or "").replace("_D0", "")
            if m.get("type") != "AircraftFuelTank":
                problems.append(f"{kind}.{name}: fuelTankIndex is for AircraftFuelTank modules")
            if not isinstance(index, int) or isinstance(index, bool) or not 0 <= index <= 3:
                problems.append(f"{kind}.{name}: fuelTankIndex must be the model's tank place 0-3")
            if (data.get("source") or {}).get("damage") is None:
                problems.append(f"{kind}.{name}: fuelTankIndex needs source.damage, the table with the tank places")
    for kind, modules in kinds[:2]:
        for m in modules or []:
            _engine_link(problems, f"{kind}.{m.get('name') or (m.get('chunk') or '').replace('_D0', '')}", m)
    for kind, modules in kinds:
        for m in modules or []:
            name = m.get("name") or (m.get("chunk") or "").replace("_D0", "")
            for key in ("oilEngineIndex", "governorEngineIndex"):
                engine = m.get(key)
                if engine is not None and (not isinstance(engine, int) or isinstance(engine, bool) or engine < 0):
                    problems.append(f"{kind}.{name}: {key} must be an engine number from 0")
            part = m.get("il2Part")
            if part is not None and (not isinstance(part, str) or not part):
                problems.append(f"{kind}.{name}: il2Part must be a damage part name or none")
    if drivers != 1:
        problems.append(f"modules: exactly one driver (has {drivers})")


def _gunners(problems, gunners):
    """Each gunner position names itself once, mans one turret no other position mans, and has an export."""
    names, turrets = set(), set()
    for i, entry in enumerate(gunners):
        where = f"gunners[{i}]"
        name = entry.get("name")
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9]+", name or ""):
            problems.append(f"{where}.name must be letters and digits (it names Art/Gunners/<name>)")
        elif name in names:
            problems.append(f"{where}.name {name} is used twice")
        names.add(name)
        turret = entry.get("turret")
        if not isinstance(turret, int) or isinstance(turret, bool) or turret < 0:
            problems.append(f"{where}.turret must be an index into flightTurretDatas")
        elif turret in turrets:
            problems.append(f"{where}.turret {turret} is manned twice")
        turrets.add(turret)
        if not entry.get("export"):
            problems.append(f"{where}.export must name the gunner export folder")


def body(spec):
    """Problems of the spec body; the header is checked when the spec loads."""
    data = spec.data
    problems = [f"unknown key {path}" for path in unknown(data)]
    if data.get("frame") not in (None, "il2", "unity"):
        problems.append("frame must be il2 or unity")
    for key in ("cockpit", "bombAimer"):
        if data.get(key) is not None and not data[key].get("export"):
            problems.append(f"{key}.export must name the {key} export folder")
    _gunners(problems, data.get("gunners") or [])
    points = data.get("points") or []
    _unique(problems, "points", points)
    for p in points:
        if "hook" in p:
            if not spec.is_il2 or not isinstance(p["hook"], str) or not p["hook"].strip() or "at" in p:
                problems.append(f"points.{p.get('name')}: hook must name an IL-2 model hook and replaces at")
        else:
            _vector(problems, f"points.{p.get('name')}.at", p.get("at"))
    if data.get("gear") is not None:
        _gear(problems, data["gear"])
    _wing_fold(problems, data.get("wingFold") or [])
    _canopy(problems, data.get("canopy") or [])
    if data.get("airBrake") is not None:
        _air_brake(problems, data["airBrake"])
    surfaces = data.get("surfaces") or []
    _unique(problems, "surfaces", surfaces)
    for s in surfaces:
        label = f"surfaces.{s.get('name')}"
        if not s.get("chunk"):
            problems.append(f"{label}: chunk missing")
        if s.get("group") not in SURFACE_GROUPS:
            problems.append(f"{label}: group must be {' | '.join(SURFACE_GROUPS)}")
        if s.get("te") not in HINGES:
            problems.append(f"{label}: te must be {' | '.join(HINGES)}")
        if "max" not in s:
            problems.append(f"{label}: max missing")
    wings = data.get("wings") or []
    _unique(problems, "wings", wings)
    for w in wings:
        label = f"wings.{w.get('name')}"
        _vector(problems, f"{label}.pos", w.get("pos"))
        _vector(problems, f"{label}.scale", w.get("scale"))
        if w.get("rot") is not None:
            _vector(problems, f"{label}.rot", w["rot"])
        if w.get("surface") is not None and all(s.get("name") != w["surface"] for s in surfaces):
            problems.append(f"{label}: surface {w['surface']} is not in surfaces")
    if data.get("fuselage") is None:
        problems.append("fuselage box missing")
    else:
        _vector(problems, "fuselage.center", data["fuselage"].get("center"))
        _vector(problems, "fuselage.size", data["fuselage"].get("size"))
    if data.get("cg") is not None:
        _vector(problems, "cg", data["cg"])
    engines = data.get("engines") or []
    if not engines:
        problems.append("engines: at least one (FlightDataEditor needs an Engine)")
    for e in engines:
        if not e.get("pivot") or not e.get("fastProp"):
            problems.append("engines: pivot and fastProp are node names")
        curve = e.get("thrustCurve") or []
        if len(curve) < 2 or any(not isinstance(k, list) or len(k) != 2 for k in curve):
            problems.append("engines: thrustCurve needs at least two [knots, fraction] keys")
        if not e.get("sound"):
            problems.append(f"engines.{e.get('pivot')}: sound missing (a FlightFmodSoundData asset)")
    _modules(problems, data, spec.damage_links())
    if data.get("hitPoints", 0) <= 0:
        problems.append("hitPoints must be positive")
    if data.get("cacheData") is None:
        problems.append("cacheData missing")
    else:
        for key in ("MainCameraFollowTarget", "BotPoint", "FFRefer"):
            _vector(problems, f"cacheData.{key}", data["cacheData"].get(key))
    info = data.get("info") or {}
    if not info.get("defaultName"):
        problems.append("info.defaultName missing")
    if info.get("isModuleReady") is not True:
        problems.append("info.isModuleReady must be true (the loader runs module damage only when true; Validate refuses "
                        "false)")
    if not (data.get("arcade") or {}).get(CATEGORY_FIELD):
        problems.append(f"arcade.{CATEGORY_FIELD} missing (an eFlightCausualType name)")
    radar_cross_section = (data.get("arcade") or {}).get(RADAR_CROSS_SECTION_FIELD)
    if not isinstance(radar_cross_section, (int, float)) or radar_cross_section <= 0:
        problems.append(f"arcade.{RADAR_CROSS_SECTION_FIELD} missing or not positive (m2 enemy radars see)")
    bullets = data.get("bullets") or []
    _unique(problems, "bullets", bullets)
    for b in bullets:
        if not b.get("assemble"):
            problems.append(f"bullets.{b.get('name')}: assemble name missing")
        if "template" in b and (not isinstance(b["template"], str) or not b["template"]):
            problems.append(f"bullets.{b.get('name')}: template names the BulletData to copy, or is left out for the "
                            "project's bulletTemplate (templates.json)")
    group = data.get("group")
    if group is not None and (not isinstance(group, str) or not group.startswith(("Assets/", "Packages/"))):
        problems.append("group must be the asset path of the NestBuildGroup or VehicleBuildGroup Register adds to")
    weapons = data.get("weapons") or []
    _unique(problems, "weapons", weapons, "weaponName")
    for w in weapons:
        if not w.get("assemble"):
            problems.append(f"weapons.{w.get('weaponName')}: assemble missing")
        if not w.get("firePoints"):
            problems.append(f"weapons.{w.get('weaponName')}: firePoints missing")
        if not w.get("sound"):
            problems.append(f"weapons.{w.get('weaponName')}: sound missing (a BulletFmodSound asset)")
    return problems


def _boxes(data):
    """(name, centre, rotation, half size) of the arcade colliders the dynamics prefab gets."""
    fuselage = data["fuselage"]
    yield "fuselage", fuselage["center"], [0, 0, 0, 1], [v / 2 for v in fuselage["size"]]
    for w in data.get("wings") or []:
        scale = w["scale"]
        half = [scale[0] / 2, scale[1] * 0.05, scale[2] / 2]  # BoxCollider size (1, 0.1, 1)
        yield f"wings.{w['name']}", w["pos"], mathx.euler(w.get("rot") or [0, 0, 0]), half


def parked(spec):
    """The arcade aircraft at rest on its legs: its colliders stay above the ground with the struts fully compressed."""
    data, problems = spec.data, []
    hooks = sorted((spec.body(leg["deployed"]) for leg in (data.get("gear") or {}).get("legs") or []),
                   key=lambda point: point[2])
    if len(hooks) < 2:
        return problems
    split = max(range(1, len(hooks)), key=lambda i: hooks[i][2] - hooks[i - 1][2])
    aft, fore = hooks[:split], hooks[split:]

    def mean(group, axis):
        return sum(point[axis] for point in group) / len(group)

    za, ya = mean(aft, 2), mean(aft, 1)
    zf, yf = mean(fore, 2), mean(fore, 1)
    if zf - za < 0.1:
        return problems
    slope = (yf - ya) / (zf - za)
    for name, centre, rotation, half in _boxes(data):
        worst = 0.0
        for corner in range(8):
            offset = [half[i] if corner >> i & 1 else -half[i] for i in range(3)]
            point = mathx.add(centre, mathx.rotate(rotation, offset))
            ground = ya + (point[2] - za) * slope + STRUT_TRAVEL_PAST_REST
            worst = max(worst, ground - point[1])
        if worst > 1e-3:
            problems.append(f"{name}: reaches {worst:.2f} m below the ground of the parked aircraft "
                            f"(struts fully compressed); shorten or raise the box")
    return problems


def nodes(spec, art):
    """Every node the spec names exists once in the model, and every module chunk has collision pieces."""
    data, problems = spec.data, []
    count, collision = {}, set()
    for node in art.walk():
        count[node.name] = count.get(node.name, 0) + 1
        if COLLISION_TAG in node.name:
            collision.add(node.name[:node.name.index(COLLISION_TAG)])

    def need(what, name):
        if not name:
            return
        if name not in count:
            problems.append(f"{what}: node {name} not in the model")
        elif count[name] > 1:
            problems.append(f"{what}: node {name} is not unique ({count[name]} in the model)")

    for name in data.get("inactive") or []:
        need("inactive", name)
    for m in data.get("modules") or []:
        for level, name in m.get("stateChunks", {}).items():
            for node in name if isinstance(name, list) else [name]:
                need(f"{m['chunk']}.stateChunks.{level}", node)
    for entry in spec.damage_links():
        if entry.get("visualChunk"):
            need("damage visual", entry["visualChunk"])
    for leg in (data.get("gear") or {}).get("legs") or []:
        for name in leg["wheels"]:
            need(f"gear.{leg['leg']}.wheels", name)
        need(f"gear.{leg['leg']}.strut", (leg.get("strut") or {}).get("node"))
        need(f"gear.{leg['leg']}.steer", leg.get("steer"))
        for c in leg["chunks"]:
            need(f"gear.{leg['leg']}", c["chunk"])
    for panel in data.get("wingFold") or []:
        need("wingFold", panel["chunk"])
    for part in data.get("canopy") or []:
        need("canopy", part["chunk"])
    for part in (data.get("airBrake") or {}).get("parts") or []:
        need("airBrake", part["chunk"])
    for s in data.get("surfaces") or []:
        need(f"surfaces.{s['name']}", s["chunk"])
    for e in data.get("engines") or []:
        need("engines.pivot", e["pivot"])
        need("engines.fastProp", e["fastProp"])
    for m in data.get("modules") or []:
        need(f"modules.{m['chunk']}", m["chunk"])
        if m["chunk"] not in collision:
            problems.append(f"modules: {m['chunk']} has no {COLLISION_TAG} pieces")
    points = {p["name"] for p in data.get("points") or []}
    for w in data.get("weapons") or []:
        for fire in w["firePoints"]:
            if fire not in points:
                need(f"weapons.{w['weaponName']}.firePoints", fire)
    positions = [(key, data.get(key)) for key in ("cockpit", "bombAimer")]
    positions += [(f"gunners[{i}]", entry) for i, entry in enumerate(data.get("gunners") or [])]
    for key, position in positions:
        if position:
            problems += [f"{key}.hide: node {n} is not in the model" for n in position.get("hide") or [] if n not in count]
    return problems

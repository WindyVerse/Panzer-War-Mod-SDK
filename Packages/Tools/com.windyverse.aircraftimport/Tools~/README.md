# Aircraft import tools

## damage.py

The game uses the visible aircraft mesh to generate the exterior shell and the vehicle's `<type>.damage.json` to place internal game objects. See `BF-109F-2.damage.json` for an existing configuration.

```text
blender -b --factory-startup -P damage.py -- <type>.damage.json <work-directory>/<type>.build.json
editor_run(id="AircraftDamage", action="Apply", params={"build": "<...>.build.json"})
editor_run(id="AircraftImport", action="Pack", params={"manifest": "<type>.build.manifest.json"})
```

A full build manifest rebuilds the damage prefab. Reapply the damage recipe afterward and then pack. The recipe affects the parts named in the file. The Bf 109 keeps its importer-generated landing gear. The original IL-2 `__col_` meshes provide the physical collision data for the realistic flight simulation.

The report compares virtual rays against the visible skin for `shells` and `shells_and_modules`, and reports the exposed fraction of each game module. The project targets fewer than 0.5% misses and 4% false positives. Coordinates use the IL-2 aircraft frame in metres, with X forward, Y left and Z up.

| Field | Meaning |
| --- | --- |
| `shell.slices`, `maxTris` | Number of convex segments along the long axis and maximum triangles per segment. Override with `parts.<chunk>`. |
| `shell.minWidth` | Exclude disconnected details narrower than this in two dimensions. |
| `shell.keep` | Keep the existing exterior shape for the listed parts. |
| `shell.cut.<chunk>` | Box regions to exclude from a visible mesh when deriving a shell. |
| `plates` | Separate box-shaped plates with thickness. |
| `modules` with `chunk` | Geometry modes include `spar` with a chordwise `band`, `core` inset toward the center, and `fill`. The vertical-tail variant uses `span: "z"`. |
| `modules` with `name` | Box-shaped game module. An existing module gets a replacement shape. Define `type` and `hp` when adding one. |
| `modules` with `from`, `to`, `width` | Narrow shapes such as cable and pipe representations. |
| `modules` with `of` and `name` | Derive a named module from a mesh part. |
| `control` | Maps a `SurfaceControlRope` to the game's `Aileron`, `Elevator` or `Rudder` control in realistic flight. |
| `weapon` | Index of a fire point in `weapons[].firePoints`. One game module can bind to one weapon. |
| `il2Part`, `engine`, `fuelTankIndex`, `oilEngineIndex`, `governorEngineIndex` | Profile links for new modules defined here with `type` and `hp`. Define links for existing modules in the aircraft spec. |

Airframe and fuel tank modules (`MainStructure`, `WingSurface`, `SurfaceControlRope`, `AircraftFuelTank`) stay inside the skin: when more than 0.5% of a module's surface lies outside every shell, the run makes it smaller step by step, each time taking whichever parameter leaves the least outside (a spar's `thickness`, chord `band` or span `sections`; a core's `scale` or `length`; a fill's `scale`), and prints a `FIT` line with the module's outside share before and after, the volume it kept and the parameters it ended with. It shrinks either about the middle of the whole part or about the part's own lines (each spar section's mid surface, the centre line of a core's cross-sections) and keeps the fitting result with more volume. A module that still pokes out is a `PROBLEM`: give it a shape that suits the part, for example spar `sections` clear of a notch. Crew, gear, turrets and other modules may reach outside the skin.

A module is convex, giving a game ray at most one entry and one exit. The realistic simulation resolves modules through the profile's named `moduleLinks` in `RealisticModuleDamageManager.ResolveLink`. An unlinked game module receives local damage only. A `Breech` without `weapon` binds to the first fire system. Use `AircraftAmmoBox` for aircraft, which lack the ground-vehicle ammunition manager that `AmmoShell` depends on. Aircraft ammunition boxes have no cook-off behavior. Arcade flight does not simulate control-cable damage.

## AircraftBuild manifest executor

```text
editor_run(id="AircraftBuild", action="Check", params={"manifest": "<...>.manifest.json"})
editor_run(id="AircraftBuild", action="Apply", params={"manifest": "<...>.manifest.json"})
```

The `aircraft-build/1` format takes `format`, `requires.executor`, `root` and `ops[]`, with optional `generator`, `expect` and `report`. The executor validates the whole manifest before writing. It checks operations and fields, containment within `root`, types, references and nodes. Reapplying updates assets in place and preserves GUIDs. Naming conventions belong to the generator.

| Operation | Inputs and behavior |
| --- | --- |
| `asset.copy` | Copy bytes from a project file at `from` to `path`. |
| `asset.write` | Write a ScriptableObject or Material from `type`, optional `template` and `fields`. Materials also accept `textures` (asset reference, null, or `{"$template": true}`) and `colors`. Aircraft materials set `reapplyMaterialTemplate` to copy the shader, keywords and render state on reimport before assigning textures and overrides. |
| `mesh.write` | Supply `vertices`, `subMeshes`, `normals` and `uv`. |
| `mesh.combine` | Combine model-node meshes into one submesh using `parts[{model, node, matrix}]`. Matrices are row-major 4 × 4. |
| `importer` | Set public importer properties with `set` and map model material slots to assets with `remap`. A full material table uses `replaceMaterialRemaps: true` to remove obsolete mappings. |
| `anim.clip` | Supply `frameRate`, `loop` and `curves[]` with node, type, property and curve. |
| `anim.controller` | Supply `parameters`, `states`, `defaultState` and `transitions`. `ifMissing` defaults to true. |
| `prefab` | Define the `root` tree with name, activation, layer, nested `instance`, optional `unpack`, `components[{type, fields}]` and `children`. Address nodes by their pre-unpack paths in `edits[]` to `delete`, set `active`, `removeComponents` or apply `components`. |

References to nodes use their final paths. The keys in `fields` are serialized property paths as exported by `AircraftInspect`.

| Reference or value | Syntax |
| --- | --- |
| Asset or subasset | `{"$asset": "<relative-to-root or full path>", "sub": "<type/name>"}`. Plain asset paths and GUIDs are also accepted. |
| Node or component | `{"$node": "<path>"}` or `{"$component": ["<path>", "<type>", 0]}` |
| Retained value or new identity | `{"$keep": "<field>", "else": <value>}` or `{"$newGuid": true}` |
| Curve | `{"$curve": [[time, value]], "tangents": "zero"}` |
| New object or array | `{"$new": true}` or `{"$new": <count>}` applies C# defaults before other fields. |

Enums accept names or numbers. The actual type of an `asset.write` may be a subclass supplied by the template. If a nested instance refers to a prefab generated by an earlier operation, the preflight checks its type.

To round-trip a dumped vehicle folder through the executor, run the following commands with an Apply and Dump between them.

```powershell
python dump_to_manifest.py base.json Assets/_Temp/<type> m.json --project ../../../Projects/DE
python compare.py base.json applied.json --ignore-guid --ignore "*_pre.prefab"
```

## aircraft.py

The standard-library Python generator handles decisions about naming, defaults and grouping outside the Unity editor. Supply the aircraft, art sources, cockpit and node mappings in the spec. The same importer builds F4U-1A, YAK-3 and BF-109F-2.

Each crew position accepts `initialVisibility`, a map of cockpit node names to booleans. A true entry shows a
node at assembly. A false entry hides it. Unlisted nodes keep their exported visibility. This setting leaves
runtime switches and the airframe `hide` list alone. IL-2 exports supply the node names for validation.
After editing visibility, stage the source, regenerate the manifests, apply the cockpit data and cook it.
Check the renderer and its material on the cooked prefab.

```powershell
python aircraft.py check <spec>
python aircraft.py stage <spec> --dry-run
python aircraft.py stage <spec> --overwrite
python aircraft.py profile <spec> --aerolab <AeroLab.csproj>
python aircraft.py plan-import <spec>
# Apply <folder>/<type>.import.manifest.json with AircraftBuild.
python aircraft.py inspect-args <spec>
# Run AircraftInspect.Model with the printed arguments and out=<inspect.json>.
python aircraft.py plan-build <spec> --inspect <inspect.json>
# Apply <folder>/<type>.build.manifest.json with AircraftBuild.
```

`check` reads the spec and source files. `stage` copies source bytes into the aircraft folder and retains existing Unity metadata. `plan-import` writes texture and mesh settings, material assignments and transparency parameters. Inspect the imported FBX before planning the build because the resulting transforms depend on the importer settings. `plan-build` then writes the artwork, data, landing gear, cockpit data, physics prefabs and associated game assets.

Inspection carries forward existing values, including `keepOnRebuild` entries for damage appearance and wrecks, engine `moduleGuid`, `assetGuid`, hitbox `guid` and the realistic-profile reference. Use `inspect-args --previous <directory>` to read a different baseline. Apply the separate game damage recipe after a full build. Manifests default to the aircraft folder and are versioned with the assets. Override the destination with `-o`. Regenerate the build manifest after changing the spec so that `expect` corresponds to the current data.

Use `--root <asset-directory>` to assemble a comparison in a different folder, and `--project` to select the Unity project. Without it the project is the one the spec lies in, else the shell under `Projects/` that lists both the folder's package and `com.windyverse.aircraftimport`. The original two reference aircraft were compared against the former editor importer during migration. The remaining `AircraftImport` actions take `manifest` for `Profile`, `Validate`, `Pack`, `Thumbnail` and `Register`. `Hooks` takes `folder`.

The `profile` command invokes `Tools/AeroLab/il2/il2_profile.py import` and needs .NET to build the AeroLab type export. It searches upward from the spec for the project file. Override with `--aerolab` or `AEROLAB`. When the IL2 directory includes a damage table, the command passes spec module links and additional linked modules from `<type>.damage.json` to `--module-links`. It writes `Data/Profile.json` and the audit outside the editor. `AircraftImport.Profile` creates the Unity asset. Realistic data comes from the source import. [Aircraft data format](../../../Docs/dev/Flight/AircraftData.md)

Project-specific assets come from `aircraft_import/templates.json`: one row per project, chosen by the provider package the project carries (client: `com.shanghaiwindy.coreresources`, mod SDK: `com.shanghaiwindy.middlelayer`). A row names the material templates, the cockpit material pattern (null where the project builds no cockpit), the module box and shell material, the airframe physic material written into `FlightData.airframeMaterial`, the bullet template a spec bullet without `template` copies, and the register group a spec without `group` uses (null in the mod SDK). The editor reads the same table through `AircraftTemplates`. `Shared/` holds the assets the mod SDK row needs that the SDK does not ship. [Import standard §13.1](../../../Docs/dev/Flight/AircraftImport.md)

## compare.py

Compare two `AircraftInspect.Dump` exports. Use `--ignore-guid` for exports from different folders and `--ignore` to exclude matching file paths.

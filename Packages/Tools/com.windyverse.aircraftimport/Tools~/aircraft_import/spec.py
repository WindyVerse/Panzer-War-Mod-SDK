"""The aircraft spec's header, and where its files live in the project."""
import json
import os
import re

BUILTIN_PREFIX = "BuiltIn-"
# The package whose editor actions apply the manifests: a project without it cannot build an aircraft.
IMPORT_PACKAGE = "com.windyverse.aircraftimport"
CURRENT_SCHEMA = 1
# What a module stands for in the flight model (the profile's moduleLinks).
LINK_KEYS = ("il2Part", "engine", "fuelTankIndex", "oilEngineIndex", "governorEngineIndex")
# A variable left in a source path after expansion: $NAME, ${NAME} or %NAME%.
UNSET_VARIABLE = re.compile(r"\$\{?(\w+)\}?|%(\w+)%")
# A Windows-style variable, which os.path.expandvars leaves alone off Windows.
WINDOWS_VARIABLE = re.compile(r"%(\w+)%")


def _windows_value(match):
    """The variable's value; an unset one stays as written."""
    return os.environ.get(match.group(1), match.group(0))


class SpecError(Exception):
    pass


def module_name(module):
    """A module's node in the hit box prefab."""
    return module.get("name") or (module.get("chunk") or "").replace("_D0", "")


class Project:
    """Maps asset paths of a Unity project to files, following file: packages of its manifest."""

    def __init__(self, directory):
        self.directory = os.path.abspath(directory)
        manifest = os.path.join(self.directory, "Packages", "manifest.json")
        if not os.path.isfile(manifest):
            raise SpecError(f"{directory} is not a Unity project (no Packages/manifest.json)")
        with open(manifest, encoding="utf-8") as f:
            self.dependencies = json.load(f)["dependencies"]

    @staticmethod
    def find(start, folder):
        """The Unity project above start that builds folder: the project start lies in, else a shell under an
        ancestor's Projects/ whose manifest lists folder's package and this importer (IMPORT_PACKAGE, whose editor
        actions run the build). Several such shells need --project."""
        package = folder.split("/")[1] if folder.startswith("Packages/") else None
        current = os.path.abspath(start)
        while True:
            if os.path.isfile(os.path.join(current, "Packages", "manifest.json")):
                return Project(current)
            shells = os.path.join(current, "Projects")
            if package and os.path.isdir(shells):
                found = []
                for name in sorted(os.listdir(shells)):
                    manifest = os.path.join(shells, name, "Packages", "manifest.json")
                    if not os.path.isfile(manifest):
                        continue
                    dependencies = Project(os.path.join(shells, name)).dependencies
                    if package in dependencies and IMPORT_PACKAGE in dependencies:
                        found.append(name)
                if len(found) == 1:
                    return Project(os.path.join(shells, found[0]))
                if found:
                    raise SpecError(f"{package} is in the projects {', '.join(found)} under {shells}: pass --project")
            parent = os.path.dirname(current)
            if parent == current:
                raise SpecError(f"no Unity project above {start} lists {package or folder}; pass --project")
            current = parent

    def file(self, asset_path):
        parts = asset_path.split("/")
        if parts[0] == "Assets":
            return os.path.join(self.directory, *parts)
        if parts[0] == "Packages" and len(parts) > 1:
            source = self.dependencies.get(parts[1], "")
            if source.startswith("file:"):
                base = os.path.normpath(os.path.join(self.directory, "Packages", source[5:]))
                return os.path.join(base, *parts[2:])
            embedded = os.path.join(self.directory, "Packages", parts[1])
            if os.path.isdir(embedded):
                return os.path.join(embedded, *parts[2:])
        raise SpecError(f"{asset_path}: no folder for it in {self.directory}")


class Spec:
    def __init__(self, path, root=None):
        self.path = os.path.abspath(path)
        if not os.path.isfile(self.path):
            raise SpecError(f"no aircraft spec at {self.path}")
        with open(self.path, encoding="utf-8-sig") as f:
            try:
                self.data = json.load(f)
            except json.JSONDecodeError as e:
                raise SpecError(f"{self.path}: {e}") from None
        problems = self._header_problems()
        if problems:
            raise SpecError(f"{self.path}:\n  " + "\n  ".join(problems))
        self.source = self.data["source"]
        self.is_il2 = self.source["kind"] == "il2"
        # A different root builds the same spec into another folder.
        self.folder = root or self.data["folder"]
        self.name = self.data["vehicleName"]
        self.short_name = self.name[len(BUILTIN_PREFIX):] if self.name.startswith(BUILTIN_PREFIX) else self.name
        self.model_file = self.source["type"] + ".fbx" if self.is_il2 else os.path.basename(self.source["model"])
        self.model_stem = os.path.splitext(self.model_file)[0]

    def _header_problems(self):
        d, p = self.data, []
        if d.get("schema") != CURRENT_SCHEMA:
            p.append(f"schema must be {CURRENT_SCHEMA}")
        name = d.get("vehicleName")
        if not name or re.search(r'[<>:"/\\|?*\x00-\x1f]', name):
            p.append("vehicleName must be a file-name-safe name (BuiltIn-<Name> for official aircraft)")
        folder = d.get("folder") or ""
        if not folder.startswith(("Assets/", "Packages/")) or ".." in folder or "\\" in folder or folder.endswith("/"):
            p.append("folder must be a project asset folder like Packages/<package>/<...>/<Name>")
        source = d.get("source")
        if not isinstance(source, dict):
            return p + ["source missing"]
        kind = source.get("kind")
        if kind == "il2":
            paint = source.get("paint", {})
            if not isinstance(paint, dict) or not all(k and isinstance(v, str) and v for k, v in paint.items()):
                p.append("source.paint maps material names to IL-2 texture paths")
            if not all(source.get(k) for k in ("type", "export", "flightModel", "contacts")):
                p.append("source (il2): type, export, flightModel and contacts are required")
            if not source.get("reference") and not all(source.get(k) for k in ("parameters", "powertrain", "gear")):
                p.append("source (il2): provide reference or all three dump paths: parameters, powertrain, gear")
        elif kind == "generic":
            if not source.get("model") or not source.get("modelInfo"):
                p.append("source (generic): model and modelInfo are required")
            given = sum(source.get(k) is not None for k in ("parameters", "powertrain", "gear", "flightModel"))
            if 0 < given < 4:
                p.append("source (generic): parameters, powertrain, gear and flightModel come together (or none: "
                         "arcade only)")
            if given == 4 and source.get("contacts") is None:
                p.append("source (generic): a realistic aircraft needs contacts")
        else:
            p.append("source.kind must be il2 or generic")
        return p

    def body_size(self, a):
        il2 = (self.data.get("frame") or ("il2" if self.is_il2 else "unity")) == "il2"
        return [a[1], a[2], a[0]] if il2 else [a[0], a[1], a[2]]

    def body(self, a):
        """Points and hooks in model-root coordinates; IL-2 frames are x forward, y left, z up."""
        il2 = (self.data.get("frame") or ("il2" if self.is_il2 else "unity")) == "il2"
        return [-a[1], a[2], a[0]] if il2 else [a[0], a[1], a[2]]

    def damage_modules(self):
        """Modules of <Short>.damage.json (beside the spec)."""
        path = os.path.join(os.path.dirname(self.path), f"{self.short_name}.damage.json")
        if not os.path.isfile(path):
            return []
        with open(path, encoding="utf-8-sig") as f:
            try:
                config = json.load(f)
            except json.JSONDecodeError as e:
                raise SpecError(f"{path}: {e}") from None
        entries = config.get("modules") or []
        for entry in entries:
            if entry.get("visualChunk") and not entry.get("il2Part"):
                raise SpecError(f"{path}: declare il2Part for visualChunk {entry['visualChunk']}")
        return entries

    def damage_links(self):
        """The damage modules that carry link keys: ones the damage tool adds."""
        return [m for m in self.damage_modules() if any(k in m for k in LINK_KEYS)]

    def resolve(self, path):
        """A source path of the spec: environment variables expanded, relative to the spec file."""
        if not path:
            return None
        expanded = WINDOWS_VARIABLE.sub(_windows_value, os.path.expandvars(path))
        unset = UNSET_VARIABLE.search(expanded)
        if unset:
            raise SpecError(f"{self.path}: source path {path} needs the environment variable "
                            f"{unset.group(1) or unset.group(2)}, which is not set")
        path = expanded
        return os.path.normpath(path if os.path.isabs(path) else os.path.join(os.path.dirname(self.path), path))

"""The template assets generated materials and hit boxes start from, and the shared assets the build links.

The client and the mod SDK keep them in different packages, so templates.json lists one set per providing package and a
project takes the first set whose provider its manifest carries. A null entry is a template that project does not have.
aircraft.py selects the set once the project is known; the plan modules read it through active().

"kits" names the shared material kits (national pilots, national markings): each kind's folder relative to the Art
root. A material row binds one with "kit": "<kind>/<name>/<material>", and every aircraft using it shares one copy in
the set's sharedLibrary under <kind>/<name>."""
import json
import os

from .spec import SpecError

FORMAT = "aircraft-templates/2"
TABLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "templates.json")
TABLE_KEYS = ("format", "kits", "sets")
SET_KEYS = ("provider", "project", "material", "transparentMaterial", "cockpitMaterial", "moduleBox", "shellMaterial",
            "airframeMaterial", "bulletTemplate", "registerGroup", "sharedLibrary")
# cockpitMaterial: null where the project cannot build cockpits. registerGroup: null where there is no project-wide
# group (a mod project: each spec names its pack's group).
OPTIONAL_KEYS = ("cockpitMaterial", "registerGroup")
SURFACE_PLACEHOLDER = "{surface}"


class Templates:
    def __init__(self, row, kits):
        self.provider = row["provider"]
        self.project = row["project"]
        self.material = row["material"]
        self.transparent_material = row["transparentMaterial"]
        self.cockpit_material_pattern = row["cockpitMaterial"]
        self.module_box = row["moduleBox"]
        self.shell_material = row["shellMaterial"]
        self.airframe_material = row["airframeMaterial"]
        self.bullet_template = row["bulletTemplate"]
        self.shared_library = row["sharedLibrary"]
        self.register_group = row["registerGroup"]
        self.kits = kits

    def paths(self):
        paths = [self.material, self.transparent_material, self.module_box, self.shell_material, self.airframe_material,
                 self.bullet_template]
        for optional in (self.cockpit_material_pattern, self.register_group):
            if optional:
                paths.append(optional)
        return paths

    def cockpit_material(self, surface):
        if not self.cockpit_material_pattern:
            raise SpecError(f"the {self.project} templates have no cockpit materials, so this project cannot build "
                            "a cockpit: leave the spec's cockpit out")
        return self.cockpit_material_pattern.replace(SURFACE_PLACEHOLDER, surface)

    def kit(self, reference):
        """A kit reference "<kind>/<name>/<material>": the kit's folder relative to the Art root, its folder in the
        shared library and the material's name."""
        parts = reference.split("/") if isinstance(reference, str) else []
        if len(parts) != 3 or not all(p.isascii() and p.isalnum() for p in parts) or parts[0] not in self.kits:
            raise SpecError(f"invalid kit {reference!r}: <kind>/<name>/<material>, kind one of {sorted(self.kits)}")
        kind, name, material = parts
        return f"{self.kits[kind]}/{name}", f"{self.shared_library}/{kind}/{name}", material


def _load():
    with open(TABLE, encoding="utf-8") as f:
        table = json.load(f)
    unknown = sorted(set(table) - set(TABLE_KEYS))
    if unknown or table.get("format") != FORMAT:
        raise SpecError(f"{TABLE}: format must be {FORMAT}, unknown keys {unknown}")
    if not all(isinstance(v, str) for v in table["kits"].values()):
        raise SpecError(f"{TABLE}: kits maps each kind to its folder")
    rows = []
    for index, row in enumerate(table["sets"]):
        unknown = sorted(set(row) - set(SET_KEYS))
        missing = [key for key in SET_KEYS if key not in row or (row[key] is None and key not in OPTIONAL_KEYS)]
        if unknown or missing:
            raise SpecError(f"{TABLE}: sets[{index}] unknown keys {unknown}, missing {missing}")
        rows.append(row)
    return rows, table["kits"]


_active = None


def use(project):
    """Select the set for this project and check its templates exist."""
    global _active
    rows, kits = _load()
    for row in rows:
        if row["provider"] not in project.dependencies:
            continue
        templates = Templates(row, kits)
        for path in templates.paths():
            file = project.file(path.replace(SURFACE_PLACEHOLDER, "Opaque"))
            if not os.path.isfile(file):
                raise SpecError(f"{project.directory}: the {templates.project} template {path} is missing ({file})")
        _active = templates
        return templates
    providers = ", ".join(row["provider"] for row in rows)
    raise SpecError(f"{project.directory} carries none of the template providers in {TABLE} ({providers})")


def active():
    if _active is None:
        raise SpecError("no template set selected: aircraft.py selects one after it finds the project")
    return _active

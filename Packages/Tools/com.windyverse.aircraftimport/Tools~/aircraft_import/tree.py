"""The aircraft's art hierarchy as the generator sees it: the inspected model under a "Model" child."""
from .spec import SpecError

COLLISION_TAG = "__col_"


class Node:
    def __init__(self, name, parent, position=(0, 0, 0), rotation=(0, 0, 0, 1), scale=(1, 1, 1)):
        self.name = name
        self.parent = parent
        self.children = []
        self.position = list(position)
        self.rotation = list(rotation)
        self.scale = list(scale)
        self.active = True
        self.renderer = None  # {"enabled": bool, "materials": [asset path]}
        self.mesh = None  # {"center": [...], "vertices": [...], "triangles": [...]}
        self.source = None  # path in the tree before any edit
        if parent is not None:
            parent.children.append(self)

    def walk(self):
        """Depth first, this node included: the order of GetComponentsInChildren."""
        yield self
        for child in list(self.children):
            yield from child.walk()

    def under(self, other):
        """True for other itself and everything below it."""
        node = self
        while node is not None:
            if node is other:
                return True
            node = node.parent
        return False

    def remove(self):
        self.parent.children.remove(self)

    @property
    def path(self):
        """The executor's node path: "" is the root, "name~n" the n-th sibling of that name."""
        if self.parent is None:
            return ""
        index = 0
        for sibling in self.parent.children:
            if sibling is self:
                break
            index += sibling.name == self.name
        name = f"{self.name}~{index}" if index else self.name
        above = self.parent.path
        return f"{above}/{name}" if above else name


def art_tree(root_name, inspect):
    root = Node(root_name, None)
    by_source = {}
    for data in inspect["nodes"]:
        source = data["path"]
        if source == "":
            node = Node("Model", root, data["position"], data["rotation"], data["scale"])
            node.source = "Model"
        else:
            above = source.rsplit("/", 1)[0] if "/" in source else ""
            node = Node(data["name"], by_source[above], data["position"], data["rotation"], data["scale"])
            node.source = f"Model/{source}"
        node.active = data["active"]
        node.renderer = dict(data["renderer"]) if "renderer" in data else None
        node.mesh = data.get("mesh")
        by_source[source] = node
    return root


def find(root, name):
    for node in root.walk():
        if node.name == name:
            return node
    raise SpecError(f"node {name} not found under {root.name}")

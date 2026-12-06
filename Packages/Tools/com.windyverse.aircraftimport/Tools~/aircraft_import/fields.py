"""Nested values <-> serialized property paths. A grown array runs no C# initializers: give every field."""
import re


def flatten(value, prefix="", into=None):
    into = {} if into is None else into
    # A "$..." value and a curve written key by key are single values.
    if isinstance(value, dict) and not any(k.startswith("$") for k in value) and not {"keys", "pre"} <= set(value):
        for key, item in value.items():
            flatten(item, f"{prefix}.{key}" if prefix else key, into)
    elif isinstance(value, Array):
        into[f"{prefix}.Array.size"] = len(value)
        for i, item in enumerate(value):
            flatten(item, f"{prefix}.Array.data[{i}]", into)
    else:
        into[prefix] = value
    return into


class Array(list):
    """A serialized array; plain lists are single values (vectors, colors)."""


def unflatten(flat):
    """The dumped fields of an object as nested dicts and Arrays."""
    root = {}
    for path, value in flat.items():
        if path.endswith("@type"):
            continue
        parts = re.sub(r"\.Array\.data\[(\d+)\]", r".#\1", path).split(".")
        if parts[-2:] == ["Array", "size"]:
            _descend(root, parts[:-2], Array(None for _ in range(value)))
            continue
        _descend(root, parts, value)
    return root


def _descend(root, parts, value):
    node = root
    for i, part in enumerate(parts):
        last = i == len(parts) - 1
        if part.startswith("#"):
            index = int(part[1:])
            if last:
                node[index] = value
                return
            if node[index] is None:
                node[index] = {}
            node = node[index]
        else:
            if last:
                node.setdefault(part, value)
                return
            node = node.setdefault(part, {})

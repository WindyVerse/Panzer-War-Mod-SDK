"""The few Unity transform operations the generator needs. Vectors are (x, y, z), quaternions (x, y, z, w)."""
import math


def add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def distance(a, b):
    return math.sqrt(dot(sub(a, b), sub(a, b)))


def multiply(a, b):
    """Quaternion product a * b: b is applied first."""
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by,
            aw * by + ay * bw + az * bx - ax * bz,
            aw * bz + az * bw + ax * by - ay * bx,
            aw * bw - ax * bx - ay * by - az * bz]


def conjugate(q):
    return [-q[0], -q[1], -q[2], q[3]]


def angle_axis(degrees, axis):
    half = math.radians(degrees) / 2
    s = math.sin(half)
    return [axis[0] * s, axis[1] * s, axis[2] * s, math.cos(half)]


def rotate(q, v):
    u = q[:3]
    t = [2 * c for c in cross(u, v)]
    return add(add(v, [q[3] * c for c in t]), cross(u, t))


def to_parent(node, point):
    scaled = [point[i] * node.scale[i] for i in range(3)]
    return add(node.position, rotate(node.rotation, scaled))


def from_parent(node, point):
    local = rotate(conjugate(node.rotation), sub(point, node.position))
    return [local[i] / node.scale[i] if node.scale[i] else 0.0 for i in range(3)]


def to_root(node, point):
    """A point of node's local space in the space of the tree's root; the root itself is identity."""
    while node.parent is not None:
        point = to_parent(node, point)
        node = node.parent
    return point


def from_root(node, point):
    chain = []
    while node.parent is not None:
        chain.append(node)
        node = node.parent
    for n in reversed(chain):
        point = from_parent(n, point)
    return point


def world_rotation(node):
    result = [0, 0, 0, 1]
    while node.parent is not None:
        result = multiply(node.rotation, result)
        node = node.parent
    return result


def matrix(position, rotation, scale=(1, 1, 1)):
    """Row-major 4x4 of translate * rotate * scale."""
    columns = [rotate(rotation, [scale[0], 0, 0]), rotate(rotation, [0, scale[1], 0]),
               rotate(rotation, [0, 0, scale[2]])]
    rows = [[columns[0][r], columns[1][r], columns[2][r], position[r]] for r in range(3)]
    return rows + [[0, 0, 0, 1]]


def matmul(a, b):
    return [[sum(a[r][k] * b[k][c] for k in range(4)) for c in range(4)] for r in range(4)]


def local_to_root(node):
    result = matrix([0, 0, 0], [0, 0, 0, 1])
    while node.parent is not None:
        result = matmul(matrix(node.position, node.rotation, node.scale), result)
        node = node.parent
    return result


def rigid_inverse(position, rotation):
    back = conjugate(rotation)
    return matrix(rotate(back, [-c for c in position]), back)


def transform_point(m, p):
    return [m[r][0] * p[0] + m[r][1] * p[1] + m[r][2] * p[2] + m[r][3] for r in range(3)]


def euler(degrees):
    """Quaternion.Euler: z first, then x, then y."""
    x, y, z = degrees
    return multiply(multiply(angle_axis(y, [0, 1, 0]), angle_axis(x, [1, 0, 0])), angle_axis(z, [0, 0, 1]))

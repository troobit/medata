"""Reads MetaFood3D's scanned meshes and renders them from above (specs/training/design.md, Further datasets):
one ray through each pixel's centre, onto a flat plane the object stands on as it was scanned. The camera is
at the origin, x right, y down and z away from it.
"""

from dataclasses import dataclass
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZipFile

import numpy as np
from PIL import Image

from datasets.datasets import describe, locate
from datasets.skips import Skipped

UNIT_CHECK = "unit check"
MM_PER_UNIT = 1000
EXTENT_MM = (10, 400)
"""Where a mesh's longest side lies when its unit is the one assumed."""
STRAY_SHARE, STRAY_MM = 0.001, 20
"""A face is a stray when it lies this far outside all but the outermost share of the mesh's area, at either
end of any axis. Ten of the 637 scans have some, 80 to 240 mm from the food."""

SIZE = (640, 480)
LENS = (617.0, 617.0, 320.0, 240.0)
"""fx, fy, cx and cy in pixels, a pixel's centre being at its index plus a half: Nutrition5k's lens."""
PLANE_MM = 350.0
PLANE_GREY = 200
FINER = 3
"""Rays for each pixel along each side. The middle one gives the depth and their mean the colour."""


@dataclass
class Object:
    name: str
    """Its category and its own name, which is not unique alone."""
    category: str
    mesh: Path
    texture: Path


@dataclass
class Mesh:
    points: np.ndarray
    """In mm, z up."""
    faces: np.ndarray
    """The three points of each triangle."""
    texture_points: np.ndarray
    """u to the right and v up, from 0 to 1."""
    texture_faces: np.ndarray


@dataclass
class View:
    photo: Image.Image
    depth: np.ndarray
    """In mm along the lens's axis; the plane's where no ray met the mesh."""
    food: np.ndarray
    """Where a ray met the mesh."""


def read_objects() -> list[Object]:
    meshes = locate("metafood3d/3D_Mesh")
    objects = []
    for mesh in sorted(meshes.glob("*/*/*.obj")):
        category, name = mesh.relative_to(meshes).parts[:2]
        texture = next(locate(f"metafood3d_textures/3D_Mesh/{category}/{name}").iterdir())
        objects.append(Object(f"{category}__{name}", category, mesh, texture))
    return objects


def read_weights() -> dict[str, float]:
    """The grams of each object that has a weight, by its name in lower case: the workbook of
    `metafood3d_nutrition` and the folders of the meshes differ in case."""
    main = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
    with ZipFile(locate(describe("metafood3d_nutrition")["files"][0]["path"])) as workbook:
        strings = ElementTree.fromstring(workbook.read("xl/sharedStrings.xml"))
        sheet = ElementTree.fromstring(workbook.read("xl/worksheets/sheet1.xml"))
    texts = ["".join(part.text or "" for part in text.iter(f"{main}t")) for text in strings]
    weights = {}
    for row in sheet.iter(f"{main}row"):
        cells = {}
        for cell in row:
            value = cell.findtext(f"{main}v")
            if value is not None:
                # Text is kept by its number in the shared strings.
                text = texts[int(value)] if cell.get("t") == "s" else value
                cells[cell.get("r").rstrip("0123456789")] = text.strip()
        # Below the headings, A is the category, B the object and D its weight.
        if cells.get("D", "").replace(".", "", 1).isdigit():
            weights[f"{cells['A']}__{cells['B']}".lower()] = float(cells["D"])
    return weights


def read_mesh(file: Path) -> Mesh:
    """The faces of an `.obj` file, whose unit is the metre, cut into triangles."""
    lines = file.read_bytes().split(b"\n")

    def rows(kind: bytes) -> list[bytes]:
        return [line.removeprefix(kind) for line in lines if line.startswith(kind)]

    def numbers(rows: list[bytes], type: type) -> np.ndarray:
        return np.fromstring(b" ".join(rows).replace(b"/", b" "), dtype=type, sep=" ")

    points, texture_points, faces = rows(b"v "), rows(b"vt "), rows(b"f ")
    # A corner is a point, a texture point and a normal, counted from 1. A face of n corners is n - 2
    # triangles about its first one.
    corners = numbers(faces, np.int64).reshape(-1, 3) - 1
    sizes = np.array([face.count(b"/") // 2 for face in faces])
    face, place = _expanded(sizes - 2)
    first = (np.cumsum(sizes) - sizes)[face]
    triangles = corners[np.stack([first, first + place + 1, first + place + 2], axis=1)]
    # A point may have a colour after its place.
    points = numbers(points, float).reshape(len(points), -1)[:, :3] * MM_PER_UNIT
    triangles = triangles[~_strays(points[triangles[:, :, 0]])]
    mesh = Mesh(
        points=points,
        faces=triangles[:, :, 0],
        texture_points=numbers(texture_points, float).reshape(len(texture_points), -1),
        texture_faces=triangles[:, :, 1],
    )
    low, high = _box(mesh)
    if not EXTENT_MM[0] <= (high - low).max() <= EXTENT_MM[1]:
        raise Skipped(UNIT_CHECK)
    return mesh


def _strays(triangles: np.ndarray) -> np.ndarray:
    """Which triangles, given by their corners, are specks a scan has apart from the food."""
    a, b, c = np.moveaxis(triangles, 1, 0)
    areas = np.linalg.norm(np.cross(b - a, c - a), axis=1)
    strays = np.zeros(len(triangles), dtype=bool)
    for place in triangles.mean(axis=1).T:
        order = place.argsort()
        share = areas[order].cumsum() / areas.sum()
        low, high = place[order][np.searchsorted(share, (STRAY_SHARE, 1 - STRAY_SHARE))]
        strays |= (place < low - STRAY_MM) | (place > high + STRAY_MM)
    return strays


def _box(mesh: Mesh) -> tuple[np.ndarray, np.ndarray]:
    """The two far corners of the box round the faces."""
    corners = mesh.points[mesh.faces]
    return corners.min(axis=(0, 1)), corners.max(axis=(0, 1))


def _expanded(counts: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """A row for each of the things that are counted: whose it is, and which of them, from 0."""
    whose = np.repeat(np.arange(len(counts)), counts)
    return whose, np.arange(len(whose)) - np.repeat(np.cumsum(counts) - counts, counts)


def volume_cm3(mesh: Mesh) -> float:
    """The volume its surface encloses: the sum of the signed tetrahedra on its triangles."""
    a, b, c = (mesh.points[mesh.faces[:, corner]] for corner in range(3))
    return abs(float(np.einsum("ij,ij->", a, np.cross(b, c)))) / 6 / 1000


def render(mesh: Mesh, texture: Image.Image) -> View:
    low, high = _box(mesh)
    x, y = (mesh.points - (low + high) / 2)[:, :2].T
    points = np.stack([x, -y, PLANE_MM - (mesh.points[:, 2] - low[2])], axis=1)

    width, height = (side * FINER for side in SIZE)
    lens = [length * FINER for length in LENS]
    pixels, depths, faces, weights = _first_hits(points, mesh.faces, lens, width, height)

    depth = np.full(width * height, PLANE_MM)
    depth[pixels] = depths
    food = np.zeros(width * height, dtype=bool)
    food[pixels] = True

    u, v = np.einsum("ij,ijk->ki", weights, mesh.texture_points[mesh.texture_faces[faces]])
    colours = np.asarray(texture.convert("RGB"))
    rows, columns = colours.shape[:2]
    row = np.clip(((1 - v) * rows).astype(int), 0, rows - 1)
    column = np.clip((u * columns).astype(int), 0, columns - 1)
    photo = np.full((width * height, 3), PLANE_GREY, dtype=np.float32)
    photo[pixels] = colours[row, column]
    photo = photo.reshape(SIZE[1], FINER, SIZE[0], FINER, 3).mean(axis=(1, 3))

    middle = np.s_[FINER // 2 :: FINER, FINER // 2 :: FINER]
    return View(
        photo=Image.fromarray(photo.round().astype(np.uint8)),
        depth=depth.reshape(height, width)[middle],
        food=food.reshape(height, width)[middle],
    )


def _first_hits(points: np.ndarray, faces: np.ndarray, lens: list[float], width: int, height: int):
    """Where the ray through each pixel's centre first meets a triangle: the pixels that have such a point,
    its depth, its triangle and the weights of the triangle's corners there."""
    fx, fy, cx, cy = lens
    z = points[:, 2]
    seen = np.stack([fx * points[:, 0] / z + cx, fy * points[:, 1] / z + cy], axis=1)[faces]

    # Every pixel whose centre is in the rectangle round a triangle, as pairs of the two.
    first = np.maximum(np.ceil(seen.min(axis=1) - 0.5), 0).astype(int)
    last = np.minimum(np.floor(seen.max(axis=1) - 0.5), (width - 1, height - 1)).astype(int)
    across, down = np.maximum(last - first + 1, 0).T
    face, place = _expanded(across * down)
    column, row = first[face, 0] + place % across[face], first[face, 1] + place // across[face]

    # The weight of a corner in the image is the area of the triangle the pixel makes with the other two.
    x, y = np.moveaxis(seen[face] - np.stack([column + 0.5, row + 0.5], axis=1)[:, None], 2, 0)
    after, before = [1, 2, 0], [2, 0, 1]
    areas = x[:, after] * y[:, before] - x[:, before] * y[:, after]
    whole = areas.sum(axis=1)
    inside = ((areas >= 0).all(axis=1) | (areas <= 0).all(axis=1)) & (whole != 0)
    face, pixel = face[inside], row[inside] * width + column[inside]

    # In space the weights go by 1 ÷ z, which is what is linear across an image.
    weights = areas[inside] / whole[inside, None] / z[faces[face]]
    depth = 1 / weights.sum(axis=1)
    weights *= depth[:, None]

    nearest = np.lexsort((depth, pixel))
    nearest = nearest[np.diff(pixel[nearest], prepend=-1) != 0]
    return pixel[nearest], depth[nearest], face[nearest], weights[nearest]

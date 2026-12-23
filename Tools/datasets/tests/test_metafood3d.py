"""The MetaFood3D reader: the mesh file, the unit check, the mesh's volume and the ray-caster."""

import numpy as np
import pytest
from PIL import Image

from datasets import metafood3d
from datasets.metafood3d import Mesh
from datasets.skips import Skipped

# The corners of a box's faces, seen from outside: two triangles for each.
FACES = [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]


def box(width: float, depth: float, height: float, at=(0.0, 0.0, 0.0)) -> Mesh:
    """A box in mm with one corner at `at`, z up. Its top has the texture's left half, its sides the right."""
    corners = np.array([(x, y, z) for z in (0, height) for y in (0, depth) for x in (0, width)], dtype=float)
    triangles = np.array([part for a, b, c, d in FACES for part in ((a, b, c), (a, c, d))])
    top = (corners[triangles][:, :, 2] == height).all(axis=1)
    return Mesh(
        points=corners + at,
        faces=triangles,
        texture_points=np.array([(0.25, 0.5), (0.75, 0.5)]),
        texture_faces=np.where(top, 0, 1)[:, None].repeat(3, axis=1),
    )


def join(*meshes: Mesh) -> Mesh:
    counts = np.cumsum([0, *(len(mesh.points) for mesh in meshes)])
    return Mesh(
        points=np.concatenate([mesh.points for mesh in meshes]),
        faces=np.concatenate([mesh.faces + count for mesh, count in zip(meshes, counts, strict=False)]),
        texture_points=meshes[0].texture_points,
        texture_faces=np.concatenate([mesh.texture_faces for mesh in meshes]),
    )


@pytest.fixture
def texture() -> Image.Image:
    """Red on the left, blue on the right."""
    return Image.fromarray(np.array([[(255, 0, 0), (0, 0, 255)]], dtype=np.uint8)).resize((64, 64), 0)


def write(mesh: Mesh, file, scale=0.001) -> None:
    lines = ["# a scan", "mtllib x.mtl", "o x"]
    lines += [f"v {x * scale} {y * scale} {z * scale}" for x, y, z in mesh.points]
    lines += ["vn 0 0 1"] + [f"vt {u} {v}" for u, v in mesh.texture_points] + ["usemtl m", "s 1"]
    for corners, textures in zip(mesh.faces + 1, mesh.texture_faces + 1, strict=True):
        lines.append("f " + " ".join(f"{a}/{b}/1" for a, b in zip(corners, textures, strict=True)))
    file.write_text("\n".join(lines) + "\n")


def test_a_mesh_file_in_metres_is_read_in_millimetres(tmp_path):
    mesh = box(80, 60, 30, at=(5, 6, 7))
    write(mesh, tmp_path / "x.obj")
    found = metafood3d.read_mesh(tmp_path / "x.obj")
    assert np.allclose(found.points, mesh.points)
    assert (found.faces == mesh.faces).all() and (found.texture_faces == mesh.texture_faces).all()
    assert np.allclose(found.texture_points, mesh.texture_points)


def test_a_colour_beside_a_point_is_passed_over(tmp_path):
    write(box(80, 60, 30), tmp_path / "x.obj")
    lines = (tmp_path / "x.obj").read_text().splitlines()
    lines = [f"{line} 0.5 0.5 0.5" if line.startswith("v ") else line for line in lines]
    (tmp_path / "x.obj").write_text("\n".join(lines))
    assert np.allclose(metafood3d.read_mesh(tmp_path / "x.obj").points, box(80, 60, 30).points)


def test_a_face_of_more_corners_is_cut_into_triangles(tmp_path):
    write(box(80, 60, 30), tmp_path / "x.obj")
    lines = (tmp_path / "x.obj").read_text().splitlines()
    kept = [line for line in lines if not line.startswith("f ")]
    whole = ["f " + " ".join(f"{corner + 1}/1/1" for corner in face) for face in FACES[2:]]
    cut = [line for line in lines if line.startswith("f ")][:4]
    (tmp_path / "x.obj").write_text("\n".join([*kept, *whole, *cut]))
    found = metafood3d.read_mesh(tmp_path / "x.obj")
    assert found.faces.shape == found.texture_faces.shape == (12, 3)
    assert metafood3d.volume_cm3(found) == pytest.approx(144)


def test_a_speck_far_from_the_object_is_left_out(tmp_path, texture):
    alone, scanned = box(80, 60, 30), box(80, 60, 30)
    speck = np.array([(200, -150, -90), (201, -150, -90), (200, -149, -90)], dtype=float)
    scanned.points = np.vstack([scanned.points, speck])
    number = len(alone.points)
    scanned.faces = np.vstack([scanned.faces, [(number, number + 1, number + 2)]])
    scanned.texture_faces = np.vstack([scanned.texture_faces, [(0, 0, 0)]])
    write(scanned, tmp_path / "x.obj")
    found = metafood3d.read_mesh(tmp_path / "x.obj")
    assert len(found.faces) == len(found.texture_faces) == 12
    assert (metafood3d.render(found, texture).depth == metafood3d.render(alone, texture).depth).all()


@pytest.mark.parametrize("longest, passes", [(9.9, False), (10.1, True), (399, True), (401, False)])
def test_a_mesh_must_be_10_to_400_mm_at_its_longest(tmp_path, longest, passes):
    write(box(5, longest, 5), tmp_path / "x.obj")
    if passes:
        metafood3d.read_mesh(tmp_path / "x.obj")
    else:
        with pytest.raises(Skipped, match="^unit check$"):
            metafood3d.read_mesh(tmp_path / "x.obj")


def test_a_mesh_in_millimetres_fails_the_unit_check(tmp_path):
    write(box(80, 60, 30), tmp_path / "x.obj", scale=1)
    with pytest.raises(Skipped, match="^unit check$"):
        metafood3d.read_mesh(tmp_path / "x.obj")


def test_the_volume_is_the_meshs_own_wherever_it_lies():
    assert metafood3d.volume_cm3(box(40, 50, 60)) == pytest.approx(120)
    assert metafood3d.volume_cm3(box(40, 50, 60, at=(500, -300, 20))) == pytest.approx(120)


# The ray-caster. A pixel's centre is at its index plus a half, so the middle of the image is a corner.


def test_a_box_is_seen_from_above_at_its_top_and_the_plane_everywhere_else(texture):
    view = metafood3d.render(box(80, 40, 30), texture)
    assert view.photo.size == (640, 480) and view.depth.shape == view.food.shape == (480, 640)
    assert (view.depth[~view.food] == 350).all()
    # The top is flat: a distance along the axis, not along the ray, is the same all over it.
    assert np.allclose(view.depth[view.food], 320)
    rows, columns = np.nonzero(view.food)
    assert np.ptp(columns) + 1 == pytest.approx(617 * 80 / 320, abs=1)
    assert np.ptp(rows) + 1 == pytest.approx(617 * 40 / 320, abs=1)
    assert (columns.min() + columns.max() + 1) / 2 == pytest.approx(320, abs=0.6)
    assert (rows.min() + rows.max() + 1) / 2 == pytest.approx(240, abs=0.6)


def test_a_mesh_stands_on_the_plane_as_it_was_scanned(texture):
    view = metafood3d.render(box(80, 40, 30, at=(100, 200, -50)), texture)
    assert view.depth.min() == pytest.approx(320) and view.depth.max() == 350


def test_the_image_is_not_mirrored(texture):
    # A tall post at the corner of a slab with the greatest x and y: right and up in the image.
    view = metafood3d.render(join(box(100, 100, 10), box(10, 10, 60, at=(90, 90, 0))), texture)
    row, column = np.unravel_index(view.depth.argmin(), view.depth.shape)
    assert column > 320 and row < 240


def test_the_nearest_surface_is_the_one_seen(texture):
    above = box(40, 40, 5, at=(20, 20, 50))
    for mesh in (join(box(80, 80, 20), above), join(above, box(80, 80, 20))):
        view = metafood3d.render(mesh, texture)
        assert view.depth[240, 320] == pytest.approx(350 - 55)
        assert np.unique(view.depth[view.food].round(3)).tolist()[0] == pytest.approx(295)
        assert view.depth[240, 320 - 65] == pytest.approx(330)


def test_a_slope_is_met_where_each_ray_meets_it(texture):
    """A wedge rising from 0 to 40 mm over 80 mm: z = 350 − 20 − x ÷ 2, and x = z (u − 320) ÷ 617."""
    wedge = box(80, 80, 40)
    wedge.points[wedge.points[:, 0] == 0, 2] = 0
    view = metafood3d.render(wedge, texture)
    slope = (np.arange(280, 360) + 0.5 - 320) / 617
    assert np.allclose(view.depth[240, 280:360], 330 / (1 + slope / 2))


def test_the_photo_has_the_textures_colour_at_the_point_seen(texture):
    photo = np.asarray(metafood3d.render(box(80, 40, 30), texture).photo)
    assert photo[240, 320].tolist() == [255, 0, 0]
    assert photo[5, 5].tolist() == [metafood3d.PLANE_GREY] * 3


def test_a_texture_point_just_outside_the_texture_is_at_its_edge(texture):
    mesh = box(80, 40, 30)
    mesh.texture_points = np.array([(-1e-18, 1 + 1e-18), (1.0, 0.0)])
    assert metafood3d.render(mesh, texture).food.any()


def test_the_objects_are_named_by_category_and_object(store):
    for name in ("Almonds/almond_3", "Bell Pepper/pepper_1", "Almond(bowl)/almond_3"):
        store.write(f"metafood3d/3D_Mesh/{name}/x.obj", "")
        store.write(f"metafood3d_textures/3D_Mesh/{name}/x.jpg", "")
    found = metafood3d.read_objects()
    assert [(object.name, object.category) for object in found] == [
        ("Almond(bowl)__almond_3", "Almond(bowl)"),
        ("Almonds__almond_3", "Almonds"),
        ("Bell Pepper__pepper_1", "Bell Pepper"),
    ]
    assert found[0].mesh == store.data / "metafood3d/3D_Mesh/Almond(bowl)/almond_3/x.obj"
    assert found[0].texture == store.data / "metafood3d_textures/3D_Mesh/Almond(bowl)/almond_3/x.jpg"

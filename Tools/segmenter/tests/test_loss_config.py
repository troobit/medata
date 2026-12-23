"""The choice of loss, the class weights, the repeat factors and the boundary weights."""

import math

import numpy as np
import pytest

from segmenter import loss_config
from segmenter.loss_config import boundary_weight_map, class_weights, repeat_factors, resolve_loss


def test_a_loss_records_the_parameters_it_uses_and_no_other():
    assert resolve_loss("ce", "sqrt_inverse", 0.7) == {"loss": "ce"}
    assert resolve_loss("dice", "sqrt_inverse", 0.7) == {"loss": "dice"}
    assert resolve_loss("focal") == {"loss": "focal", "focal_gamma": 2.0}
    assert resolve_loss("weighted_ce", "sqrt_inverse") == {
        "loss": "weighted_ce",
        "class_weighting": "sqrt_inverse",
    }
    assert resolve_loss("combined") == {"loss": "combined", "dice_weight": 0.5, "class_weighting": "none"}
    assert resolve_loss("combined", dice_weight=0.75)["dice_weight"] == 0.75


@pytest.mark.parametrize("loss, weighting", [("tversky", "none"), ("combined", "inverse_frequency")])
def test_an_unknown_loss_or_weighting_is_an_error(loss, weighting):
    with pytest.raises(ValueError, match="unknown"):
        resolve_loss(loss, weighting)


def test_weighted_cross_entropy_needs_a_weighting():
    with pytest.raises(ValueError, match="class-weighting"):
        resolve_loss("weighted_ce", "none")


@pytest.mark.parametrize(
    "loss, weighting, expected",
    [
        ("ce", "sqrt_inverse", False),
        ("focal", "sqrt_inverse", False),
        ("dice", "sqrt_inverse", False),
        ("weighted_ce", "sqrt_inverse", True),
        ("combined", "sqrt_inverse", True),
        ("combined", "none", False),
    ],
)
def test_class_weights_are_used_only_by_a_weighted_loss_with_a_weighting(loss, weighting, expected):
    assert loss_config.uses_class_weights(resolve_loss(loss, weighting)) is expected


# Class weights


def test_the_weights_are_the_square_root_of_the_inverse_frequency_with_mean_one():
    weights = class_weights([10, 200, 5000])
    assert weights[0] > weights[1] > weights[2]
    assert sum(weights) / 3 == pytest.approx(1.0)
    assert weights[0] / weights[2] == pytest.approx(math.sqrt(5001 / 11))
    assert class_weights([100, 100, 100]) == pytest.approx([1.0, 1.0, 1.0])


def test_a_class_with_no_pixel_weighs_one_and_changes_no_other():
    weights = class_weights([10, 200, 5000, 0])
    assert weights[3] == 1.0
    assert weights[:3] == pytest.approx(class_weights([10, 200, 5000]))
    assert class_weights([0, 0]) == [1.0, 1.0]


def test_a_very_rare_class_is_capped():
    assert max(class_weights([1] + [1_000_000] * 19)) == loss_config.MAX_CLASS_WEIGHT


def test_a_negative_count_is_an_error():
    with pytest.raises(ValueError):
        class_weights([1, -2])


# Repeat factors: four images, background 3 in each, class 0 in all, class 1 in half, class 2 in one.

PRESENT = [[0, 3], [0, 1, 3], [0, 3], [0, 1, 2, 3]]


def test_an_image_is_drawn_more_often_for_its_rarest_class():
    assert repeat_factors(PRESENT, 0.5, exclude=(3,)) == pytest.approx([1.0, 1.0, 1.0, math.sqrt(2.0)])
    assert repeat_factors(PRESENT, 0.25, exclude=(3,)) == [1.0] * 4


def test_an_excluded_class_never_counts():
    assert repeat_factors([[0], [0], [0], [0, 3]], 0.5, exclude=(3,)) == [1.0] * 4
    assert repeat_factors([[3], [3, 3]], 0.5, exclude=(3,)) == [1.0, 1.0]


@pytest.mark.parametrize("threshold", [0.0, 1.5])
def test_a_threshold_outside_nought_to_one_is_an_error(threshold):
    with pytest.raises(ValueError, match="threshold"):
        repeat_factors(PRESENT, threshold)


# Boundary weights: class 0 on the left four columns, class 1 on the right four.

HALVES = np.repeat([[0, 0, 0, 0, 1, 1, 1, 1]], 6, axis=0)


@pytest.mark.parametrize("band, columns", [(1, slice(3, 5)), (2, slice(2, 6))])
def test_the_band_reaches_as_many_pixels_either_side_of_the_change(band, columns):
    expected = np.ones((6, 8), dtype=np.float32)
    expected[:, columns] = 3.0
    found = boundary_weight_map(HALVES, band, 3.0)
    assert found.dtype == np.float32
    np.testing.assert_array_equal(found, expected)


def test_a_diagonal_step_counts_as_one():
    labels = np.zeros((7, 7), dtype=np.int64)
    labels[3, 3] = 1
    assert (boundary_weight_map(labels, 1, 2.0) == 2.0).sum() == 9
    assert (boundary_weight_map(labels, 2, 2.0) == 2.0).sum() == 25


def test_an_ignored_label_makes_no_boundary_and_keeps_one():
    assert (boundary_weight_map(HALVES, 2, 3.0, ignore=(1,)) == 1.0).all()
    labels = np.array([[0, 0, 2, 2, 9]] * 3)
    found = boundary_weight_map(labels, 2, 3.0, ignore=(9,))
    assert (found[:, :4] == 3.0).all() and (found[:, 4] == 1.0).all()


def test_the_edge_of_the_image_is_no_boundary():
    labels = np.zeros((8, 8), dtype=np.int64)
    labels[3:5, 3:5] = 1
    found = boundary_weight_map(labels, 1, 3.0)
    assert found[[0, -1]].max() == found[:, [0, -1]].max() == 1.0
    assert (boundary_weight_map(np.full((4, 4), 5), 1, 3.0) == 1.0).all()


@pytest.mark.parametrize(
    "arguments, named",
    [((HALVES, 0, 2.0), "band_px"), ((HALVES, 1, 0.0), "weight"), ((np.zeros((2, 2, 3)), 1, 2.0), "labels")],
)
def test_bad_arguments_are_errors(arguments, named):
    with pytest.raises(ValueError, match=named):
        boundary_weight_map(*arguments)

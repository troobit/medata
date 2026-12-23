"""The figures of the food areas, on label maps whose answers can be worked out by hand."""

import numpy as np
import pytest

from segmenter import mask_quality as quality

BACKGROUND, UNKNOWN, LIQUID, IGNORED = 33, 34, 35, 255
NON_FOOD = (BACKGROUND, LIQUID)


def empty(side=40, label=BACKGROUND) -> np.ndarray:
    return np.full((side, side), label, dtype=np.uint8)


def square(side: int, rows: slice, columns: slice) -> np.ndarray:
    mask = np.zeros((side, side), dtype=bool)
    mask[rows, columns] = True
    return mask


def scores_of(labels: np.ndarray) -> np.ndarray:
    """Scores whose highest channel at each pixel is its label."""
    return (np.arange(36)[:, None, None] == labels).astype(np.float32)


# The size figures are worked out at


def test_a_map_already_at_the_size_is_untouched():
    labels = np.arange(24).reshape(6, 4)
    assert quality.resample(labels, 4, 6) is labels


def test_resampling_takes_the_nearest_pixel_and_invents_no_label():
    labels = np.repeat(np.repeat([[1, 2], [3, 4]], 2, axis=0), 2, axis=1)
    assert quality.resample(labels, 2, 2).tolist() == [[1, 2], [3, 4]]
    assert quality.resample(np.array([[0, 1]]), 4, 1).tolist() == [[0, 0, 1, 1]]


def test_resampling_keeps_the_channels_apart():
    scores = np.zeros((36, 8, 8), dtype=np.float32)
    scores[7] = 1.0
    assert (quality.resample(scores, 4, 3)[7] == 1.0).all()
    assert quality.resample(scores, 4, 3).shape == (36, 3, 4)


@pytest.mark.parametrize("rows, columns", [(513, 385), (641, 481), (7, 3)])
@pytest.mark.parametrize("width, height", [(385, 513), (99, 100), (1, 1)])
def test_resampling_works_at_awkward_ratios(rows, columns, width, height):
    assert quality.resample(np.zeros((rows, columns)), width, height).shape == (height, width)


def test_the_boundary_figure_depends_on_the_size_which_is_why_it_is_fixed():
    labelled = square(128, slice(32, 96), slice(32, 96))
    predicted = square(128, slice(35, 96), slice(32, 96))
    smaller = [quality.resample(mask, 64, 64) for mask in (predicted, labelled)]
    assert quality.boundary_f(predicted, labelled) != quality.boundary_f(*smaller)


# Masks


def test_the_boundary_is_the_outer_ring_and_the_images_edge_is_outside():
    assert quality.boundary(square(8, slice(2, 6), slice(2, 6))).sum() == 12
    assert quality.boundary(np.ones((5, 5), dtype=bool)).sum() == 16


def test_growing_adds_a_ring_a_step():
    dot = square(9, slice(4, 5), slice(4, 5))
    assert [quality.dilate(dot, steps).sum() for steps in range(3)] == [1, 9, 25]


def test_parts_are_joined_by_diagonals_and_numbered_from_the_top_left():
    mask = np.zeros((6, 6), dtype=bool)
    mask[0, 0] = mask[1, 1] = mask[2, 5] = mask[4, 4] = True
    parts, count = quality.connected(mask)
    assert count == 3
    assert (parts[0, 0], parts[1, 1], parts[2, 5], parts[4, 4]) == (1, 1, 2, 3)
    assert (parts[~mask] == 0).all()


def test_a_long_winding_part_is_one_and_an_empty_mask_has_none():
    snake = np.zeros((20, 20), dtype=bool)
    snake[::2] = True
    for row in range(1, 20, 2):
        snake[row, 19 if row % 4 == 1 else 0] = True
    assert quality.connected(snake)[1] == 1
    assert quality.connected(np.zeros((5, 5), dtype=bool))[1] == 0


def test_the_parts_are_those_a_flood_fill_finds():
    mask = np.random.default_rng(7).random((40, 50)) > 0.6
    expected = np.zeros(mask.shape, dtype=int)
    count = 0
    for start in np.argwhere(mask):
        if expected[tuple(start)]:
            continue
        count += 1
        waiting = [tuple(start)]
        while waiting:
            row, column = waiting.pop()
            if 0 <= row < 40 and 0 <= column < 50 and mask[row, column] and not expected[row, column]:
                expected[row, column] = count
                waiting += [(row + down, column + right) for down in (-1, 0, 1) for right in (-1, 0, 1)]
    parts, found = quality.connected(mask)
    assert found == count
    np.testing.assert_array_equal(parts, expected)


def test_touching_foods_are_two_regions_and_small_ones_and_non_foods_none():
    labels = empty()
    labels[5:15, 5:15], labels[5:15, 15:25] = 1, 2
    labels[30:33, 30:33] = 1
    labels[20:30, 5:15] = LIQUID
    regions, classes = quality.find_regions(labels, NON_FOOD, quality.MIN_REGION_PX)
    assert classes.tolist() == [1, 2]
    assert [(regions == number).sum() for number in (1, 2)] == [100, 100]
    assert regions[31, 31] == regions[25, 10] == 0


# The figures


def test_overlap():
    one, other = square(4, slice(0, 2), slice(0, 4)), square(4, slice(1, 3), slice(0, 4))
    assert quality.iou(one, other) == pytest.approx(1 / 3)
    assert quality.iou(one, ~one) == 0.0
    assert quality.iou(one & ~one, other & ~other) == 1.0


def test_a_boundary_two_pixels_off_agrees_and_four_off_does_not():
    labelled = square(30, slice(5, 20), slice(5, 20))
    assert quality.boundary_f(np.roll(labelled, 2, axis=1), labelled) == 1.0
    assert 0.0 < quality.boundary_f(np.roll(labelled, 4, axis=1), labelled) < 1.0
    nothing = labelled & ~labelled
    assert quality.boundary_f(nothing, labelled) == 0.0
    assert quality.boundary_f(nothing, nothing) == 1.0


def test_a_region_is_compared_with_the_one_it_shares_most_with():
    region = square(20, slice(0, 10), slice(0, 10)).astype(np.int64)
    predicted = square(20, slice(0, 10), slice(0, 5)).astype(np.int64)
    predicted[0:2, 5:10] = 2
    assert quality.best_overlaps(region, predicted) == [0.5]
    assert quality.best_overlaps(region, np.roll(region, 10, axis=0)) == [0.0]
    assert quality.best_overlaps(region, region * 0) == [0.0]
    assert quality.best_overlaps(region * 0, predicted) == []


def test_the_shortlist_is_the_three_foods_with_the_highest_mean_score():
    regions = square(10, slice(2, 8), slice(2, 8)).astype(np.int64)
    scores = np.zeros((36, 10, 10), dtype=np.float32)
    for channel, score in {BACKGROUND: 0.9, LIQUID: 0.8, 1: 0.5, 2: 0.4, 7: 0.3, 3: 0.2}.items():
        scores[channel] = score
    # A channel that wins one pixel by far and the rest not at all has a low mean.
    scores[9, 3, 3] = 1.0
    hits = {food: quality.shortlist_hits(scores, regions, np.array([food]), NON_FOOD) for food in (7, 3, 9)}
    assert hits == {7: [True], 3: [False], 9: [False]}
    assert quality.shortlist_hits(scores, regions * 0, np.array([], dtype=int), NON_FOOD) == []


def test_an_image_scored_whole():
    labels = empty(60)
    labels[10:30, 10:30] = 1
    labels[40:50, 40:50] = LIQUID
    predicted = labels.copy()
    predicted[10:30, 20:30] = 2
    scores = scores_of(predicted) + 0.5 * scores_of(labels)
    assert quality.score_image(labels, scores, NON_FOOD, IGNORED) == {
        "food_iou": 1.0,
        "boundary_f": 1.0,
        "region_ious": [0.5],
        "shortlist_hits": [True],
    }


def test_an_unknown_food_is_food_and_an_unsupported_liquid_is_not():
    labels, predicted = empty(), empty()
    labels[:20], predicted[:20] = 1, UNKNOWN
    assert quality.score_image(labels, scores_of(predicted), NON_FOOD, IGNORED)["food_iou"] == 1.0
    predicted[:20] = LIQUID
    assert quality.score_image(labels, scores_of(predicted), NON_FOOD, IGNORED)["food_iou"] == 0.0


def test_a_pixel_left_out_counts_on_neither_side():
    labels = empty()
    labels[:20] = 1
    predicted = labels.copy()
    predicted[20:30] = 1
    labels[20:30] = IGNORED
    found = quality.score_image(labels, scores_of(predicted), NON_FOOD, IGNORED)
    assert found["food_iou"] == found["boundary_f"] == found["region_ious"][0] == 1.0


def test_a_summary_is_the_mean_over_images_or_regions_with_their_counts():
    images = [
        {"food_iou": 0.8, "boundary_f": 0.4, "region_ious": [1.0, 0.0], "shortlist_hits": [True, False]},
        {"food_iou": 0.6, "boundary_f": 0.6, "region_ious": [0.5], "shortlist_hits": [True]},
    ]
    assert quality.summarise(images) == {
        "food_iou": {"value": pytest.approx(0.7), "images": 2},
        "region_iou": {"value": pytest.approx(0.5), "images": 2, "regions": 3},
        "boundary_f2": {"value": pytest.approx(0.5), "images": 2},
        "shortlist_top3_hit": {"value": pytest.approx(2 / 3), "images": 2, "regions": 3},
    }
    assert quality.summarise([])["food_iou"] == {"value": None, "images": 0}

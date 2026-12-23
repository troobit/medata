"""Every skip reason is printed with its count, zero included (requirement 1.4)."""

from enum import StrEnum

import pytest

from datasets.skips import SkipTally


class Reason(StrEnum):
    DEPTH = "depth out of band"
    UNIT = "unit check"


def test_every_reason_is_printed_with_its_count_zero_included():
    tally = SkipTally(Reason)
    tally.skip(Reason.DEPTH)
    tally.skip(Reason.DEPTH)

    assert [line.split() for line in str(tally).splitlines()] == [
        ["skipped", "2"],
        ["depth", "out", "of", "band", "2"],
        ["unit", "check", "0"],
    ]
    assert tally.counts == {"depth out of band": 2, "unit check": 0}


def test_a_reason_outside_the_list_is_an_error():
    with pytest.raises(KeyError):
        SkipTally(Reason).skip("too dark")

"""The count of inputs a tool skipped, by reason; the phone's `SkipTally` for Python (requirement 1.4)."""

from collections.abc import Iterable


class SkipTally:
    """`reasons` is every reason a command can skip an input for, as a `StrEnum`."""

    def __init__(self, reasons: Iterable[str]):
        self.counts = {str(reason): 0 for reason in reasons}

    def skip(self, reason: str) -> None:
        self.counts[str(reason)] += 1

    def __str__(self) -> str:
        """Every reason with its count, zero included."""
        lines = [("skipped", sum(self.counts.values()))]
        lines += [(f"  {reason}", count) for reason, count in self.counts.items()]
        width = max(len(label) for label, _ in lines)
        return "\n".join(f"{label:<{width}}  {count}" for label, count in lines)


class Skipped(Exception):
    """An input a tool cannot use. Its text is the reason, one the command tallies."""

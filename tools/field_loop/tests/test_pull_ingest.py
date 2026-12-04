"""Pull, ingest, and the corpus index (tasks 15/16; Reqs 3.3-3.5, 3.7, 8.1)."""

import io
import json
import subprocess
from pathlib import Path

import pytest

from conftest import (make_fixture, make_meals_db, make_note, snapshot_of)
from field_loop import corpus, field_pull
from field_loop.ingest import NOTE_WINDOW_MS, ingest_pull, verify_snapshot

TS = 1_756_000_000_000


def build_pull(root, pull_id="20260827-1", *, captures=(), notes=(), db=None,
               slimming=None):
    """A pull directory shaped exactly as `field_pull` leaves one."""
    pull_dir = root / "pulls" / pull_id
    (pull_dir / "captures").mkdir(parents=True, exist_ok=True)
    (pull_dir / "notes").mkdir(parents=True, exist_ok=True)
    for spec in captures:
        make_fixture(pull_dir / "captures" / ("%s.fixture" % spec.pop("stem")), **spec)
    for spec in notes:
        make_note(pull_dir / "notes" / ("%s.json" % spec["note_id"]), **spec)
    if db is not None:
        make_meals_db(pull_dir / "meals.sqlite", **db)
    if slimming is not None:
        (pull_dir / "slimming_state.json").write_text(json.dumps(slimming))
    return pull_dir


# ------------------------------------------------------------- Req 3.4 counts

def test_ingest_reports_the_required_counts(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success"), "classes": (0,)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 5_000,
                "meal": {"outcome_id": "o1", "timestamp_ms": TS}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}],
            "corrections": [{"meal_id": "m1", "predicted_class": "white_rice",
                             "created_at": TS}],
            "benchmarks": [{"id": "b1", "name": "porridge", "truth_carbs_g": 27.0}]})

    summary = ingest_pull(pull, corpus_root, index)

    assert (summary.notes, summary.bundles, summary.outcomes,
            summary.corrections) == (1, 1, 1, 1)
    assert summary.joins_resolved == 1
    assert summary.db_integrity == "ok"
    assert summary.benchmarks == 1
    head = summary.lines()[0]
    for key in ("notes=1", "bundles=1", "outcome_rows=1", "correction_rows=1",
                "joins_resolved=1"):
        assert key in head


def test_reingesting_the_same_pull_changes_nothing(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success"), "classes": (0, 5)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 5_000,
                "meal": {"outcome_id": "o1", "timestamp_ms": TS}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}]})

    ingest_pull(pull, corpus_root, index)
    once = corpus.dump_index(index)
    ingest_pull(pull, corpus_root, index)
    assert corpus.dump_index(index) == once


def test_a_later_pull_accretes_rather_than_replaces(corpus_root, index):
    first = build_pull(
        corpus_root, "20260827-1",
        captures=[{"stem": corpus.stem_for(TS, "success")}])
    ingest_pull(first, corpus_root, index)
    second = build_pull(
        corpus_root, "20260828-1",
        captures=[{"stem": corpus.stem_for(TS, "success")},
                  {"stem": corpus.stem_for(TS + 90_000, "refusal")}])
    ingest_pull(second, corpus_root, index)

    stems = [r["stem"] for r in index.execute("SELECT stem FROM captures ORDER BY stem")]
    assert stems == [corpus.stem_for(TS, "success"),
                     corpus.stem_for(TS + 90_000, "refusal")]
    # Re-copied in the second pull, but the corpus dates it to the first.
    kept = index.execute("SELECT pull_id FROM captures WHERE stem = ?",
                         (corpus.stem_for(TS, "success"),)).fetchone()
    assert kept["pull_id"] == "20260827-1"
    assert len(list((corpus_root / "captures").glob("*.fixture"))) == 2


# ------------------------------------------------------------ join resolution

def test_note_joins_through_its_outcome_id(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success")}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000,
                "meal": {"outcome_id": "o1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}]})
    ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT stem, join_route FROM notes WHERE id = 'n1'").fetchone()
    assert row["stem"] == corpus.stem_for(TS, "success")
    assert row["join_route"] == "outcome_id"


@pytest.mark.parametrize("delay", [3_000, NOTE_WINDOW_MS + 60_000])
def test_meal_only_note_joins_after_relabelling(corpus_root, index, delay):
    """Review/history notes name the saved meal, not the original food class."""
    stem = corpus.stem_for(TS, "success")
    pull = build_pull(
        corpus_root,
        captures=[{"stem": stem, "classes": (0,)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + delay,
                "meal": {"meal_id": "m1"},
                "snapshot": snapshot_of(("bread_wholemeal", 93.0, 35.34))}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success",
                          "meal_id": "m1"}]})
    summary = ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT * FROM notes WHERE id = 'n1'").fetchone()
    assert row["stem"] == stem
    assert row["join_route"] == "meal_id"
    assert row["unmatched_reason"] is None
    assert summary.joins_resolved == 1


def test_explicit_outcome_precedes_meal_id(corpus_root, index):
    first, second = corpus.stem_for(TS, "success"), corpus.stem_for(TS + 1_000, "success")
    pull = build_pull(
        corpus_root,
        captures=[{"stem": first}, {"stem": second}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000,
                "meal": {"outcome_id": "o1", "meal_id": "m2"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success",
                          "meal_id": "m1"},
                         {"id": "o2", "timestamp": TS + 1_000, "outcome": "success",
                          "meal_id": "m2"}]})
    ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT stem, join_route FROM notes WHERE id = 'n1'").fetchone()
    assert (row["stem"], row["join_route"]) == (first, "outcome_id")


def test_meal_only_note_with_multiple_outcomes_stays_ambiguous(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success")}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000,
                "meal": {"meal_id": "m1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success",
                          "meal_id": "m1"},
                         {"id": "o2", "timestamp": TS + 1_000, "outcome": "success",
                          "meal_id": "m1"}]})
    summary = ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT stem, unmatched_reason FROM notes WHERE id = 'n1'").fetchone()
    assert row["stem"] is None
    assert row["unmatched_reason"] == "ambiguous_meal"
    assert summary.unmatched == {"ambiguous_meal": 1}


def test_meal_only_note_joins_when_its_bundle_arrives_later(corpus_root, index):
    stem = corpus.stem_for(TS, "success")
    first = build_pull(
        corpus_root,
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000,
                "meal": {"meal_id": "m1"},
                "snapshot": snapshot_of(("bread_wholemeal", 93.0, 35.34))}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success",
                          "meal_id": "m1"}]})
    summary = ingest_pull(first, corpus_root, index)
    assert summary.unmatched == {"missing_bundle": 1}

    later = build_pull(corpus_root, "20260828-1", captures=[{"stem": stem, "classes": (0,)}])
    ingest_pull(later, corpus_root, index)
    row = index.execute("SELECT stem, join_route FROM notes WHERE id = 'n1'").fetchone()
    assert (row["stem"], row["join_route"]) == (stem, "meal_id")

    once = corpus.dump_index(index)
    ingest_pull(later, corpus_root, index)
    assert corpus.dump_index(index) == once


@pytest.mark.parametrize("meal", [{"meal_id": "m1"}, {"outcome_id": "o1"}])
def test_known_outcome_does_not_join_a_nearby_unrelated_bundle(corpus_root, index, meal):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS + 1_000, "success"), "classes": (0,)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000, "meal": meal,
                "snapshot": snapshot_of(("white_rice", 150.0, 45.0))}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success",
                          "meal_id": "m1"}]})
    summary = ingest_pull(pull, corpus_root, index)

    assert index.execute("SELECT stem FROM notes WHERE id = 'n1'").fetchone()["stem"] is None
    assert summary.unmatched == {"missing_bundle": 1}


def test_timestamp_fallback_verifies_against_detected_classes(corpus_root, index):
    """Two bundles share the instant; only one explains what the note saw."""
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success"), "classes": (0,)},
                  {"stem": corpus.stem_for(TS, "success-2"), "classes": (21,)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 4_000,
                "meal": {"timestamp_ms": TS},
                "snapshot": snapshot_of(("banana", 118.0, 27.0))}])
    ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT stem, join_route FROM notes WHERE id = 'n1'").fetchone()
    assert row["stem"] == corpus.stem_for(TS, "success-2")   # class 21 = banana
    assert row["join_route"] == "timestamp_window"


def test_note_without_a_capture_timestamp_uses_the_window(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success"), "classes": (0,)}],
        notes=[{"note_id": "n1", "created_at_ms": TS + NOTE_WINDOW_MS - 1,
                "meal": {"meal_id": "m1"},
                "snapshot": snapshot_of(("white_rice", 150.0, 45.0))}])
    ingest_pull(pull, corpus_root, index)
    assert index.execute(
        "SELECT stem FROM notes WHERE id = 'n1'").fetchone()["stem"]


def test_a_note_outside_the_window_is_unmatched_not_dropped(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success")}],
        notes=[{"note_id": "n1", "created_at_ms": TS + NOTE_WINDOW_MS + 60_000,
                "meal": {"meal_id": "m1"}}])
    summary = ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT stem, unmatched_reason FROM notes "
                        "WHERE id = 'n1'").fetchone()
    assert row["stem"] is None
    assert row["unmatched_reason"] == "never_present"
    assert summary.unmatched == {"never_present": 1}


def test_unmatched_reason_deleted_when_protection_outlived_the_row(corpus_root, index):
    """The outcome row is gone; its protection row is not. Req 3.5's `deleted`."""
    pull = build_pull(
        corpus_root,
        notes=[{"note_id": "n1", "created_at_ms": TS + 3_000,
                "meal": {"outcome_id": "o-gone"}}],
        db={"protected": ["o-gone"]})
    summary = ingest_pull(pull, corpus_root, index)

    assert index.execute("SELECT unmatched_reason FROM notes WHERE id = 'n1'"
                         ).fetchone()["unmatched_reason"] == "deleted"
    assert summary.unmatched == {"deleted": 1}


def test_unmatched_reason_never_present_for_an_unknown_outcome(corpus_root, index):
    pull = build_pull(
        corpus_root,
        notes=[{"note_id": "n1", "created_at_ms": TS,
                "meal": {"outcome_id": "o-unknown"}}],
        db={"outcomes": []})
    summary = ingest_pull(pull, corpus_root, index)
    assert summary.unmatched == {"never_present": 1}


def test_missing_bundle_is_its_own_reason(corpus_root, index):
    """The outcome joined; the bundle it names was never pulled."""
    pull = build_pull(
        corpus_root,
        notes=[{"note_id": "n1", "created_at_ms": TS + 1_000,
                "meal": {"outcome_id": "o1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}]})
    summary = ingest_pull(pull, corpus_root, index)
    assert summary.unmatched == {"missing_bundle": 1}


def test_eviction_of_a_protected_outcome_is_reported_as_a_defect(corpus_root, index):
    """Req 3.2 makes this impossible. Its occurrence is a defect signal, and
    the ingest says so rather than filing it as ordinary data loss."""
    first = build_pull(
        corpus_root, "20260827-1",
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}],
            "protected": ["o1"]})
    ingest_pull(first, corpus_root, index)

    second = build_pull(corpus_root, "20260828-1",
                        db={"outcomes": [], "protected": ["o1"]})
    summary = ingest_pull(second, corpus_root, index)

    assert summary.evicted_defect == ["o1"]
    assert any("DEFECT protected_outcome_evicted" in line for line in summary.lines())


def test_non_meal_notes_ingest_without_a_join_attempt(corpus_root, index):
    """Req 7.1: the same persistence and pull, no estimation join to make."""
    pull = build_pull(
        corpus_root,
        notes=[{"note_id": "n1", "created_at_ms": TS, "screen_id": "records",
                "text": "the emoji on this row is wrong"}])
    summary = ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT meal_linked, stem, unmatched_reason FROM notes"
                        ).fetchone()
    assert (row["meal_linked"], row["stem"], row["unmatched_reason"]) == (0, None, None)
    assert summary.unmatched == {}
    assert summary.notes == 1


def test_multiple_notes_on_one_capture_all_survive(corpus_root, index):
    """Req 2.5 on the Mac side: a later note never overwrites an earlier one."""
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success")}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 1_000,
                "meal": {"outcome_id": "o1"}},
               {"note_id": "n2", "created_at_ms": TS + 9_000, "text": "and cold",
                "meal": {"outcome_id": "o1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}]})
    ingest_pull(pull, corpus_root, index)

    stems = [r["stem"] for r in index.execute("SELECT stem FROM notes ORDER BY id")]
    assert stems == [corpus.stem_for(TS, "success")] * 2


# --------------------------------------------------------- snapshot integrity

def test_a_torn_snapshot_is_refused_before_anything_is_written(corpus_root, index):
    pull = build_pull(corpus_root,
                      captures=[{"stem": corpus.stem_for(TS, "success")}])
    (pull / "meals.sqlite").write_bytes(b"SQLite format 3\x00" + b"\x00" * 200)

    with pytest.raises(SystemExit) as caught:
        ingest_pull(pull, corpus_root, index)
    assert "integrity_check" in str(caught.value)
    assert index.execute("SELECT count(*) FROM captures").fetchone()[0] == 0


def test_verify_snapshot_passes_a_sound_database(tmp_path):
    path = make_meals_db(tmp_path / "meals.sqlite")
    assert verify_snapshot(path) == "ok"


# ------------------------------------------------------- corpus index details

def test_capture_mode_and_slimming_are_indexed(corpus_root, index):
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success"),
                   "capture_path": "two_view_sfs", "with_probs": False}])
    (pull / "captures" / ("%s.slimmed" % corpus.stem_for(TS, "success"))).write_text("")
    ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT capture_mode, slimmed, model_version, "
                        "detected_classes FROM captures").fetchone()
    assert row["capture_mode"] == "two_view_sfs"
    assert row["slimmed"] == 1
    assert row["model_version"] == "ab812dc3aa9d"
    assert row["detected_classes"] == "white_rice"


def test_build_stamp_and_scale_source_backfill_from_the_join(corpus_root, index):
    """Neither is in the fixture: Req 6.2/6.6 segmentation would be blind
    without the note and outcome supplying them."""
    pull = build_pull(
        corpus_root,
        captures=[{"stem": corpus.stem_for(TS, "success")}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 2_000,
                "build_stamp": "deadbee-20260827-120000",
                "meal": {"outcome_id": "o1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"}]})
    ingest_pull(pull, corpus_root, index)

    row = index.execute("SELECT build_stamp, scale_source FROM captures").fetchone()
    assert row["build_stamp"] == "deadbee-20260827-120000"
    assert row["scale_source"] == "lidar"


def test_slimming_state_is_surfaced_in_the_summary(corpus_root, index):
    """Req 3.6: when the sweep cannot reach the watermark, the next pull says so."""
    pull = build_pull(corpus_root, slimming={
        "at_ms": TS, "footprint_bytes": 41_000_000_000,
        "watermark_bytes": 20_000_000_000, "bundles_slimmed": 112,
        "watermark_reached": False, "deferred_reason": None})
    summary = ingest_pull(pull, corpus_root, index)
    assert summary.slimming["watermark_reached"] is False
    assert any("watermark_reached=False" in line for line in summary.lines())


def test_corpus_root_follows_the_main_checkout_not_the_worktree(monkeypatch, tmp_path):
    monkeypatch.delenv(corpus.CORPUS_ENV, raising=False)
    root = corpus.corpus_root()
    assert root.name == corpus.CORPUS_DIRNAME
    assert root.parent == corpus.repo_root().parent


# -------------------------------------------------------- manifest and pruning

class RecordingTransport:
    """Stands in for devicectl: records what would have crossed the wire."""

    def __init__(self):
        self.pushed = []

    def copy_to(self, local, remote):
        self.pushed.append((remote, Path(local).read_bytes()))
        return True


def test_manifest_lists_only_verified_files_and_retirable_protections(corpus_root,
                                                                     index):
    stem = corpus.stem_for(TS, "success")
    pull = build_pull(
        corpus_root,
        captures=[{"stem": stem}],
        notes=[{"note_id": "n1", "created_at_ms": TS + 2_000,
                "meal": {"outcome_id": "o1"}}],
        db={"outcomes": [{"id": "o1", "timestamp": TS, "outcome": "success"},
                         {"id": "o2", "timestamp": TS + 60_000, "outcome": "success"}],
            "protected": ["o1", "o2"]})
    ingest_pull(pull, corpus_root, index)

    hashes = {"captures/%s.fixture" % stem: "aa" * 32, "notes/n1.json": "bb" * 32}
    manifest = field_pull.build_manifest(index, "20260827-1", hashes)

    assert manifest["bundles"] == [{"stem": stem, "sha256": "aa" * 32}]
    assert manifest["notes"] == [{"stem": "n1", "sha256": "bb" * 32}]
    # o2 has no note pointing at it in this pull, so its protection stays.
    assert manifest["protected_outcomes"] == ["o1"]


def test_manifest_push_is_two_phase_and_sentinel_verifiable(tmp_path):
    transport = RecordingTransport()
    manifest = {"pull_id": "20260827-1", "bundles": [], "notes": [],
                "protected_outcomes": []}
    assert field_pull.push_manifest(transport, manifest, tmp_path / "staging")

    (first, body), (second, sentinel_body) = transport.pushed
    assert first.endswith(corpus.MANIFEST_NAME)
    assert second.endswith(corpus.SENTINEL_NAME)
    sentinel = json.loads(sentinel_body)
    import hashlib
    assert sentinel["sha256"] == hashlib.sha256(body).hexdigest()
    assert sentinel["length"] == len(body)


def test_pull_summary_prints_corpus_size_and_the_acceptance_line(corpus_root,
                                                                 capsys):
    build_pull(corpus_root, captures=[{"stem": corpus.stem_for(TS, "success")}])
    field_pull.main(["--corpus", str(corpus_root),
                     "--pull-dir", str(corpus_root / "pulls" / "20260827-1")])
    out = capsys.readouterr().out
    assert "corpus root=" in out and "bytes=" in out
    assert corpus.SINGLE_COPY_ACCEPTANCE in out


def test_next_pull_id_counts_within_the_utc_day(corpus_root):
    from datetime import datetime, timezone
    now = datetime(2026, 8, 27, 9, 0, tzinfo=timezone.utc)
    assert field_pull.next_pull_id(corpus_root, now) == "20260827-1"
    (corpus_root / "pulls" / "20260827-1").mkdir(parents=True)
    assert field_pull.next_pull_id(corpus_root, now) == "20260827-2"


def test_devicectl_listing_is_flattened_structurally():
    payload = {"result": {"files": [
        {"name": "notes", "files": [{"name": "1-a.json"}, {"name": "1-a.png"}]},
        {"name": "meals.sqlite"}]}}
    assert field_pull._flatten_listing(payload, "Documents") == [
        "Documents/meals.sqlite", "Documents/notes/1-a.json",
        "Documents/notes/1-a.png"]


def test_listing_entries_prefer_relative_paths_and_sizes():
    payload = {"result": {"files": [
        {"name": "x.json", "relativePath": "x.json",
         "metadata": {"size": 7}, "resources": {"isDirectory": False}},
        {"name": "sub", "relativePath": "sub",
         "resources": {"isDirectory": True}}]}}
    assert field_pull._listing_entries(payload, "Documents/notes") == [
        ("Documents/notes/x.json", 7)]


def test_status_line_carries_the_req_3_8_figures(tmp_path):
    # Req 3.8 on the in-place line: fraction, bytes, throughput, ETA, and the
    # file in flight — including live bytes read off the `.partial`.
    out = io.StringIO()      # no .encoding, so the ASCII frames are exercised
    status = field_pull._StatusLine(1_000, out=out, columns=120)
    partial = tmp_path / "a.fixture.partial"
    partial.write_bytes(b"x" * 250)
    status.start("captures/a.fixture", partial)
    inflight = out.getvalue()
    status.advance(250, rate=14_500_000, eta_s=85)
    status.close()
    done = out.getvalue()[len(inflight):]
    assert inflight.endswith("  a") and " 25.0%" in inflight
    for piece in (" 25.0%", "250 B/1.0 kB", " 14.5 MB/s", "eta 1:25"):
        assert piece in done
    assert "\n" not in out.getvalue()      # in place: never a newline
    assert done.endswith("\r\x1b[K")      # the closed line is a clean one


def test_status_line_never_exceeds_the_terminal_width(tmp_path):
    # A line wider than the pane wraps, and then `\r` returns to the start of
    # the LAST row: every redraw leaves a row behind. Clipping is the fix.
    out = io.StringIO()
    status = field_pull._StatusLine(1_000, out=out, columns=60)
    status.start("captures/0001756000000001-success.fixture",
                 tmp_path / "absent.partial")
    line = out.getvalue()
    status.close()
    assert ".fixture" not in line and "captures/" not in line
    assert line.split("\x1b[K")[1].endswith("-success")  # tail survives
    assert all(len(row) < 60 for row in line.split("\r\x1b[K"))

    out = io.StringIO()
    status = field_pull._StatusLine(1_000, out=out, columns=30)
    status.start("captures/0001756000000001-success.fixture",
                 tmp_path / "absent.partial")
    status.close()
    assert all(len(row) < 30 for row in out.getvalue().split("\r\x1b[K"))


class StubPullTransport:
    """A device whose files are dict entries; records what crossed the wire."""

    def __init__(self, listing, payloads):
        self.listing = listing          # {subdirectory: [(remote, size)]}
        self.payloads = payloads        # {remote: bytes}
        self.copied = []

    def list_files(self, subdirectory):
        if subdirectory not in self.listing:
            raise subprocess.CalledProcessError(1, "devicectl")
        return self.listing[subdirectory]

    def copy_from(self, remote, local, size=None):
        if remote not in self.payloads:
            return False
        local.parent.mkdir(parents=True, exist_ok=True)
        local.write_bytes(self.payloads[remote])
        self.copied.append(remote)
        return True


def test_pull_skips_present_files_at_listed_size_and_marks_completion(corpus_root):
    pull_dir = corpus_root / "pulls" / "20260827-1"
    (pull_dir / "captures").mkdir(parents=True)
    (pull_dir / "captures" / "a.fixture").write_bytes(b"already-here")
    transport = StubPullTransport(
        {"Documents/captures": [
            ("Documents/captures/a.fixture", len(b"already-here")),
            ("Documents/captures/b.fixture", 3)]},
        {"Documents/captures/b.fixture": b"new",
         "Documents/meals.sqlite": b"db"})

    hashes = field_pull.pull_files(transport, pull_dir)

    # The present-at-size file was hashed without a wire copy; only the
    # missing ones crossed. Optional DB siblings missing is not a failure, so
    # the completion marker lands.
    assert transport.copied == ["Documents/captures/b.fixture",
                                "Documents/meals.sqlite"]
    assert set(hashes) == {"captures/a.fixture", "captures/b.fixture",
                           "meals.sqlite"}
    assert (pull_dir / field_pull.PULL_COMPLETE_NAME).exists()


def test_pull_skips_bundles_the_corpus_already_holds_but_still_lists_them(
        corpus_root, capsys):
    # A bundle the phone kept after an earlier pull is in <corpus>/captures/ at
    # its listed size: it is not copied again, and it is still hashed into the
    # manifest so the phone prunes it. A size mismatch (slimmed since) copies.
    held = corpus_root / "captures" / "held.fixture"
    held.parent.mkdir(parents=True, exist_ok=True)
    held.write_bytes(b"in-the-corpus")
    (corpus_root / "captures" / "slimmed.fixture").write_bytes(b"was-bigger")
    pull_dir = corpus_root / "pulls" / "20260827-1"
    transport = StubPullTransport(
        {"Documents/captures": [
            ("Documents/captures/held.fixture", len(b"in-the-corpus")),
            ("Documents/captures/slimmed.fixture", 4),
            ("Documents/captures/new.fixture", 3)]},
        {"Documents/captures/slimmed.fixture": b"slim",
         "Documents/captures/new.fixture": b"new",
         "Documents/meals.sqlite": b"db"})

    hashes = field_pull.pull_files(transport, pull_dir, corpus_root=corpus_root)

    assert transport.copied == ["Documents/captures/slimmed.fixture",
                                "Documents/captures/new.fixture",
                                "Documents/meals.sqlite"]
    assert hashes["captures/held.fixture"] == corpus.sha256_file(held)
    assert not (pull_dir / "captures" / "held.fixture").exists()
    lines = capsys.readouterr().out.splitlines()
    assert lines[0] == ("pull dir=20260827-1 copy bundles=2 files=7 mb=0 "
                        "present bundles=1 mb=0")
    copies = [line for line in lines if line.startswith("pull copy ")]
    assert len(copies) == 3
    assert copies[0].startswith(
        "pull copy n=1/7 file=captures/slimmed.fixture mb=0.0 secs=")
    assert lines[-1].startswith("pull copied=3 present=1 failed=0 ")


def test_pull_without_the_database_is_a_failure_and_stays_resumable(corpus_root, capsys):
    """The DB carries the outcome rows every note link resolves through, so a
    pull that lands bundles but no database has joined nothing — the state a
    real 10 GB pull reached while the miss scrolled past unremarked."""
    pull_dir = corpus_root / "pulls" / "20260827-1"
    pull_dir.mkdir(parents=True)
    transport = StubPullTransport(
        {"Documents/captures": [("Documents/captures/a.fixture", 3)]},
        {"Documents/captures/a.fixture": b"abc"})

    field_pull.pull_files(transport, pull_dir)

    out = capsys.readouterr().out
    assert "file=meals.sqlite reason=required_database" in out
    assert "failed=1" in out
    # No marker: the next run resumes this dir and retries exactly the miss.
    assert not (pull_dir / field_pull.PULL_COMPLETE_NAME).exists()


def test_resolve_pull_dir_resumes_only_incomplete_dirs(corpus_root):
    from datetime import datetime, timezone
    now = datetime(2026, 8, 27, 9, 0, tzinfo=timezone.utc)
    first = corpus_root / "pulls" / "20260827-1"
    first.mkdir(parents=True)
    assert field_pull.resolve_pull_dir(corpus_root, now) == (first, True)
    (first / field_pull.PULL_COMPLETE_NAME).write_text("{}")
    assert field_pull.resolve_pull_dir(corpus_root, now) == (
        corpus_root / "pulls" / "20260827-2", False)


def test_notes_only_pull_skips_captures_and_keeps_its_own_series(corpus_root):
    from datetime import datetime, timezone
    now = datetime(2026, 8, 27, 9, 0, tzinfo=timezone.utc)
    # A backlog pull is part-copied and unmarked: it must stay resumable.
    backlog = corpus_root / "pulls" / "20260827-1"
    backlog.mkdir(parents=True)

    notes_dir, resumed = field_pull.resolve_pull_dir(corpus_root, now, kind="notes")
    assert (notes_dir.name, resumed) == ("20260827-notes-1", False)
    notes_dir.mkdir(parents=True)

    transport = StubPullTransport(
        {"Documents/notes": [("Documents/notes/n.json", 2)],
         "Documents/captures": [("Documents/captures/big.fixture", 400_000_000)]},
        {"Documents/notes/n.json": b"{}", "Documents/meals.sqlite": b"db"})
    hashes = field_pull.pull_files(transport, notes_dir, notes_only=True)

    # The DB still crosses — it is what a note's link resolves through — but
    # the 400 MB bundle stays on the phone.
    assert transport.copied == ["Documents/notes/n.json", "Documents/meals.sqlite"]
    assert set(hashes) == {"notes/n.json", "meals.sqlite"}
    marker = json.loads((notes_dir / field_pull.PULL_COMPLETE_NAME).read_text())
    assert marker["notes_only"] is True
    # The notes dir neither renumbered nor resumed the interrupted backlog.
    assert field_pull.resolve_pull_dir(corpus_root, now) == (backlog, True)


def test_notes_only_pull_refuses_to_prune(corpus_root, capsys):
    code = field_pull.main(["--corpus", str(corpus_root), "--notes-only", "--prune"])
    assert code == 2
    assert "notes_only_cannot_prune" in capsys.readouterr().out


def test_mac_side_truth_link_survives_reingest(corpus_root, index):
    """A weighed-truth link is Mac-side and a re-pull must not wipe it.

    Regression for 2026-09-29: a `benchmark_meal_id` back-filled by hand made
    `field-derive` report ingested=1, and the next notes pull took it back to 0,
    because every outcome is re-ingested with the device's empty value.
    """
    device_row = {
        "id": "o1", "pull_id": "p1", "last_pull_id": "p1", "timestamp_ms": 1,
        "outcome": "success", "failure": None, "meal_id": "m1",
        "model_version": "coreml_abc", "benchmark_meal_id": None,
        "measurements_json": "{}", "protected": 0,
    }
    corpus.upsert_outcome(index, device_row)
    index.execute("UPDATE outcomes SET benchmark_meal_id = 'bench-1' WHERE id = 'o1'")
    index.commit()

    # The same pull again, and a later one: the device still has no link.
    corpus.upsert_outcome(index, device_row)
    corpus.upsert_outcome(index, dict(device_row, pull_id="p2", last_pull_id="p2"))
    index.commit()

    assert index.execute(
        "SELECT benchmark_meal_id FROM outcomes WHERE id = 'o1'"
    ).fetchone()[0] == "bench-1"
    # First-seen pull still wins, as before.
    assert index.execute("SELECT pull_id FROM outcomes WHERE id = 'o1'").fetchone()[0] == "p1"


def _weighed_pull(root, pull_id, *, meal_id, grams, truth, created_at,
                  captures=()):
    """A pull whose meals.sqlite carries what the review's weighed-mass entry
    writes: a `fidelity=weighed` benchmark row and the capture's outcome
    pointed at it (`GRDBPersistenceStore.attachWeighedTruth`)."""
    items = json.dumps([{"class_id": "bread_wholemeal", "grams": grams}])
    return build_pull(
        root, pull_id, captures=captures,
        db={"outcomes": [{"id": "O-ROLL", "timestamp": TS, "outcome": "success",
                          "meal_id": "M-ROLL", "benchmark_meal_id": meal_id}],
            "benchmarks": [{"id": meal_id, "created_at": created_at,
                            "name": "Bread wholemeal — weighed after capture",
                            "items": items, "truth_carbs_g": truth}]})


def test_weighed_mass_entered_on_the_phone_reaches_calibration(
        corpus_root, index, tmp_path):
    """The weighed truth needs no Mac-side edit any more.

    Before the review screen could write it, the 2026-09-29 roll (104 g) had to
    be back-filled into the index by hand. Now the device's own rows carry it,
    and the calibration join finds the bundle on the first ingest.
    """
    from field_loop import derive_dataset

    stem = corpus.stem_for(TS, "success")
    pull = _weighed_pull(corpus_root, "20261003-1", meal_id="B-ROLL",
                         grams=104.0, truth=39.52, created_at=TS + 15_000,
                         captures=[{"stem": stem, "classes": (1,)}])
    summary = ingest_pull(pull, corpus_root, index)
    assert summary.benchmarks == 1

    out = tmp_path / "calibration"
    document = derive_dataset.derive_calibration(index, corpus_root, out)
    assert document["ingested"] == 1
    # One directory per segmenter checkpoint; the bundle carries the truth.
    assert (out / "ab812dc3aa9d" / ("%s.fixture" % stem)).exists()
    row = index.execute(
        "SELECT b.truth_carbs_g, b.fidelity FROM outcomes o "
        "JOIN benchmark_meals b ON b.id = o.benchmark_meal_id "
        "WHERE o.id = 'O-ROLL'").fetchone()
    assert (row["truth_carbs_g"], row["fidelity"]) == (39.52, "weighed")


def test_a_weighed_reentry_on_the_phone_moves_the_link(corpus_root, index,
                                                      tmp_path):
    """A corrected entry re-points the outcome; the Mac follows the device.

    The device deletes the superseded meal, but ingest never deletes, so the
    old row stays in the index joined to nothing — inert, and the calibration
    set still holds the capture once, under the corrected truth.
    """
    from field_loop import derive_dataset

    stem = corpus.stem_for(TS, "success")
    first = _weighed_pull(corpus_root, "20261003-1", meal_id="B-TYPO",
                          grams=1040.0, truth=395.2, created_at=TS + 15_000,
                          captures=[{"stem": stem, "classes": (1,)}])
    ingest_pull(first, corpus_root, index)
    second = _weighed_pull(corpus_root, "20261003-notes-1", meal_id="B-FIXED",
                           grams=104.0, truth=39.52, created_at=TS + 30_000)
    ingest_pull(second, corpus_root, index)

    assert index.execute(
        "SELECT benchmark_meal_id FROM outcomes WHERE id = 'O-ROLL'"
    ).fetchone()[0] == "B-FIXED"
    document = derive_dataset.derive_calibration(index, corpus_root,
                                                 tmp_path / "calibration")
    assert document["ingested"] == 1


def test_device_truth_link_overrides_a_stale_local_one(corpus_root, index):
    """The device wins when it actually carries a link."""
    base = {
        "id": "o2", "pull_id": "p1", "last_pull_id": "p1", "timestamp_ms": 2,
        "outcome": "success", "failure": None, "meal_id": "m2",
        "model_version": "coreml_abc", "benchmark_meal_id": "local-1",
        "measurements_json": "{}", "protected": 0,
    }
    corpus.upsert_outcome(index, base)
    corpus.upsert_outcome(index, dict(base, benchmark_meal_id="device-1"))
    index.commit()
    assert index.execute(
        "SELECT benchmark_meal_id FROM outcomes WHERE id = 'o2'"
    ).fetchone()[0] == "device-1"

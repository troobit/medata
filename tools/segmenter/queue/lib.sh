#!/bin/bash
# Shared body for serial training-queue entries (docs/agent-notes/segmenter-run-queue.md).
# Sourced by each tools/segmenter/queue/NN-<name>.sh; run from the repo root.
#
#   run_variant <name> [--epochs N] -- <train.py recipe flags...>
#
# Trains into build/checkpoint_<name>.pt with the train log at
# build/train_<name>_<YYYYMMDD>.log, keeps the lineage as build/lineage-<name>.json,
# then validates on the leak-free anchor into build/validate_<name>_leakfree_v3anchor.log.
# Exit code is the validation's, or the trainer's when training fails. Never edit
# this file while the queue is live.
#
# The anchor is heldout_leakfree_v3 (2,506 images, build_anchor.py, 2026-10-03):
# every merged-corpus image outside train that survives the duplicate audit. It
# includes the merged val split, which is safe only because train.py never
# selects a checkpoint on val. The 182-image foodseg103_remapped_v2/heldout_leakfree
# anchor is kept for reading pre-merge checkpoints.
set -uo pipefail

MEDATA_ROOT="${MEDATA_ROOT:-/Users/r/repos/medata}"
PY="$MEDATA_ROOT/tools/segmenter/.venv/bin/python"
B="$MEDATA_ROOT/tools/segmenter/build"
DATA_TRAIN="$MEDATA_ROOT/data/merged_foodseg_foodrec2022"
DATA_ANCHOR="$MEDATA_ROOT/data/merged_foodseg_foodrec2022"
ANCHOR_SPLIT="heldout_leakfree_v3"

run_variant() {
    local name="$1"; shift
    local epochs=12
    while [ "$1" != "--" ]; do
        case "$1" in
            --epochs) epochs="$2"; shift 2 ;;
            *) echo "[queue] run_variant: unknown option $1" >&2; return 2 ;;
        esac
    done
    shift  # the --
    local stamp; stamp="$(date '+%Y%m%d')"
    local ckpt="$B/checkpoint_${name}.pt"
    local tlog="$B/train_${name}_${stamp}.log"
    cd "$MEDATA_ROOT" || return 2
    echo "[queue] $name: train start $(date '+%Y-%m-%d %H:%M:%S') epochs=$epochs flags: $*"
    "$PY" tools/segmenter/train.py \
        --data "$DATA_TRAIN" \
        --num-classes 36 --target-size 513 \
        --epochs "$epochs" --batch-size 16 --lr 1e-3 \
        --out "$ckpt" "$@" >> "$tlog" 2>&1 &
    local train_pid=$!
    # Stall watchdog (2026-09-27: R11 sat four hours on the Metal command queue
    # with no epoch, no sidecar and idle workers). An epoch takes ~32 min at
    # 513; if the train log has not changed for STALL_SECS the run is dead.
    local stall_secs="${MEDATA_STALL_SECS:-5400}"
    while kill -0 "$train_pid" 2>/dev/null; do
        sleep 300
        if [ -f "$tlog" ]; then
            # Time asleep is not a stall: measure from the later of the last log
            # line and the Mac's last wake (kern.waketime), or a lid-close /
            # battery sleep kills a healthy run minutes after the machine wakes.
            local last_wake; last_wake=$(sysctl -n kern.waketime 2>/dev/null | sed -E 's/.*\{ sec = ([0-9]+),.*/\1/')
            local since=$(stat -f %m "$tlog")
            if [ -n "$last_wake" ] && [ "$last_wake" -gt "$since" ] 2>/dev/null; then since=$last_wake; fi
            local age=$(( $(date +%s) - since ))
            if [ "$age" -gt "$stall_secs" ]; then
                echo "[queue] $name: STALLED — no log line for ${age}s, killing pid $train_pid $(date '+%Y-%m-%d %H:%M:%S')"
                pkill -P "$train_pid" 2>/dev/null; kill "$train_pid" 2>/dev/null
                sleep 5; kill -9 "$train_pid" 2>/dev/null
                wait "$train_pid" 2>/dev/null
                echo "[queue] $name: TRAIN STALLED exit=124 — a fresh start is safe if no $ckpt.resume.pt exists; otherwise resume with identical flags"
                return 124
            fi
        fi
    done
    wait "$train_pid"
    local rc=$?
    if [ $rc -ne 0 ]; then
        echo "[queue] $name: TRAIN FAILED exit=$rc $(date '+%Y-%m-%d %H:%M:%S') — see $tlog"
        return $rc
    fi
    echo "[queue] $name: train done $(date '+%Y-%m-%d %H:%M:%S')"
    validate_variant "$name"
}

# Also used when an orphaned trainer finished after its queue runner exited.
# Rebuild lineage from this checkpoint, never from the shared lineage.json:
# another experiment may already have overwritten that file.
validate_variant() {
    local name="$1"
    local ckpt="$B/checkpoint_${name}.pt"
    local vlog="$B/validate_${name}_leakfree_v3anchor.log"
    cd "$MEDATA_ROOT" || return 2
    echo "[queue] $name: validation start $(date '+%Y-%m-%d %H:%M:%S')"
    make model-validate SEGMENTER_PYTHON="$PY" CHECKPOINT="$ckpt" \
        LINEAGE="$B/lineage-${name}.json" DATA="$DATA_ANCHOR" \
        SPLIT="$ANCHOR_SPLIT" > "$vlog" 2>&1
    local rc=$?
    echo "[queue] $name: validation exit=$rc $(date '+%Y-%m-%d %H:%M:%S')"
    grep -E "mean food-class IoU|staple |mask " "$vlog"
    return $rc
}

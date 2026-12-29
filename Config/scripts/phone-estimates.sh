#!/bin/bash
# Prints what the trial copy recorded and fails where it is not what a whole test leaves
# (specs/training/requirements.md 18.12): `estimates` whole estimates and one that was interrupted.
#
#   phone-estimates.sh <folder with corpus/ and replay.json> <estimates> <since, in milliseconds>
set -euo pipefail

results="$1"
estimates="$2"
query() { sqlite3 -readonly "$@"; }
database="$results/corpus/snapshot/medata.sqlite"

columns="time, attempt, result, bundle, carbohydrate, coalesce(entry ->> 'error', entry ->> 'refusal') AS reason, entry ->> 'chosenMethod' AS method,
    entry ->> 'leastMemoryBytes' / 1000000 AS least_left_mb, (SELECT sum(value ->> 'milliseconds') FROM json_each(entry, '\$.durations')) AS whole_ms"
for model in reconstruction depth_completion; do
    run="(SELECT value FROM json_each(entry, '\$.shapeModels') WHERE value ->> 'role' = '$model')"
    columns="$columns, $run ->> 'result' AS $model, $run ->> 'milliseconds' AS ${model}_ms"
done
entries="WITH entries AS (SELECT $columns FROM estimation_log WHERE time >= $3)"

query -column -header "$database" "$entries SELECT substr(attempt, 1, 8) AS attempt, result, reason, method, round(carbohydrate, 1) AS grams,
    reconstruction, reconstruction_ms, depth_completion, depth_completion_ms, whole_ms, least_left_mb, bundle FROM entries ORDER BY time"

failures=0
# What is counted, how many there have to be, and how many there are.
expect() { [[ "$3" == "$2" ]] || { echo "FAIL: $1: $3 of $2"; failures=$((failures + 1)); }; }

whole="$(query "$database" "$entries SELECT count(*) FROM entries WHERE result = 'estimate' AND bundle = 'written' AND carbohydrate IS NOT NULL
    AND least_left_mb IS NOT NULL AND reconstruction = 'answered' AND reconstruction_ms IS NOT NULL
    AND depth_completion = 'answered' AND depth_completion_ms IS NOT NULL")"
expect "estimates with a total, an answer and a time of each shape model, the least memory left and a bundle" "$estimates" "$whole"

interrupted="$(query "$database" "$entries SELECT attempt FROM entries WHERE reason LIKE 'interrupted%' AND bundle = 'written'")"
expect "interrupted estimates with a bundle" 1 "$(grep -c . <<< "$interrupted" || true)"
[[ -f "$results/corpus/captures/$interrupted.medatabundle" ]] || expect "bundles of the interrupted estimate on the Mac" 1 0
expect "entries" $((estimates + 1)) "$(query "$database" "$entries SELECT count(*) FROM entries")"

same="$(query "$database" "$entries SELECT count(*) FROM entries JOIN json_each(readfile('$results/replay.json'), '\$.captures') AS replayed
    ON replayed.value ->> 'attempt' = attempt WHERE abs(replayed.value ->> 'difference') <= 0.01")"
expect "bundles that replay to their recorded total" "$estimates" "$same"

exit $((failures > 0))

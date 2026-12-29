#!/bin/bash
# Prints what the trial copy recorded and fails where it is not what a whole test leaves
# (specs/training/requirements.md 18.12): `estimates` whole estimates and one that was interrupted.
#
#   phone-estimates.sh <folder with corpus/ and replay.json> <estimates>
set -euo pipefail

results="$1"
estimates="$2"
query() { sqlite3 -readonly "$@"; }
database="$results/corpus/snapshot/medata.sqlite"

columns="time, attempt, result, bundle, carbohydrate, entry ->> 'error' AS error, entry ->> 'leastMemoryBytes' / 1000000 AS least_left_mb"
for model in reconstruction depth_completion; do
    run="(SELECT value FROM json_each(entry, '\$.shapeModels') WHERE value ->> 'role' = '$model')"
    columns="$columns, $run ->> 'result' AS $model, $run ->> 'milliseconds' AS ${model}_ms"
done
entries="WITH entries AS (SELECT $columns FROM estimation_log)"

query -column -header "$database" "$entries SELECT substr(attempt, 1, 8) AS attempt, result, error, round(carbohydrate, 1) AS grams,
    reconstruction, reconstruction_ms, depth_completion, depth_completion_ms, least_left_mb, bundle FROM entries ORDER BY time"

failures=0
# What is counted, how many there have to be, and how many there are.
expect() { [[ "$3" == "$2" ]] || { echo "FAIL: $1: $3 of $2"; failures=$((failures + 1)); }; }

whole="$(query "$database" "$entries SELECT count(*) FROM entries WHERE result = 'estimate' AND bundle = 'written' AND carbohydrate IS NOT NULL
    AND least_left_mb IS NOT NULL AND reconstruction = 'answered' AND reconstruction_ms IS NOT NULL
    AND depth_completion = 'answered' AND depth_completion_ms IS NOT NULL")"
expect "estimates with a total, an answer and a time of each shape model, the least memory left and a bundle" "$estimates" "$whole"

interrupted="$(query "$database" "SELECT attempt FROM estimation_log WHERE entry ->> 'error' LIKE 'interrupted%' AND bundle = 'written'")"
expect "interrupted estimates with a bundle" 1 "$(grep -c . <<< "$interrupted" || true)"
[[ -f "$results/corpus/captures/$interrupted.medatabundle" ]] || expect "bundles of the interrupted estimate on the Mac" 1 0
expect "entries" $((estimates + 1)) "$(query "$database" "SELECT count(*) FROM estimation_log")"

same="$(jq '[.captures[] | select(.recorded_carbohydrate != null and .difference != null and (.difference | fabs) <= 0.01)] | length' "$results/replay.json")"
expect "bundles that replay to their recorded total" "$estimates" "$same"

exit $((failures > 0))

#!/usr/bin/env bash

set -euo pipefail
export TZ=UTC

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT_UNDER_TEST="$ROOT_DIR/scripts/next_event.sh"

fail() {
  printf 'not ok - %s\n' "$*" >&2
  exit 1
}

assert_json_field() {
  local json="$1"
  local field="$2"
  local expected="$3"

  CALENDAR_JSON="$json" python3 - "$field" "$expected" <<'PY'
import json
import os
import sys

field, expected = sys.argv[1], sys.argv[2]
value = json.loads(os.environ["CALENDAR_JSON"]).get(field)
if str(value) != expected:
    raise SystemExit(f"expected {field}={expected!r}, got {value!r}")
PY
}

assert_json_bool() {
  local json="$1"
  local field="$2"
  local expected="$3"

  CALENDAR_JSON="$json" python3 - "$field" "$expected" <<'PY'
import json
import os
import sys

field = sys.argv[1]
expected = sys.argv[2].lower() == "true"
value = json.loads(os.environ["CALENDAR_JSON"]).get(field)
if value is not expected:
    raise SystemExit(f"expected {field}={expected!r}, got {value!r}")
PY
}

run_script() {
  local workdir="$1"
  local backend="$2"
  shift 2

  HOME="$workdir/home" \
  PATH="$workdir/bin:$PATH" \
  XDG_CACHE_HOME="$workdir/cache" \
  CALENDAR_BACKEND="$backend" \
  NEXT_EVENT_NOW_EPOCH="1800000000" \
    "$SCRIPT_UNDER_TEST" "$@"
}

test_gcalcli_json_contract() {
  local workdir="$1"
  local fake_gcalcli="$workdir/bin/gcalcli"
  local json_output cache_file

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$fake_gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
cat <<'EOF'
start_date	start_time	end_date	end_time	summary	location
2027-01-15	08:10	2027-01-15	08:40	Design review, Engineering	Room 2
EOF
FAKE_GCALCLI
  chmod +x "$fake_gcalcli"

  json_output="$(run_script "$workdir" gcalcli --json)"
  assert_json_field "$json_output" "id" "gcalcli:1800000600:Design review"
  assert_json_field "$json_output" "title" "Design review"
  assert_json_field "$json_output" "start_epoch" "1800000600"
  assert_json_field "$json_output" "end_epoch" "1800002400"
  assert_json_field "$json_output" "location" "Room 2"
  assert_json_bool "$json_output" "healthy" "true"

  cache_file="$workdir/cache/next-event/next_event.json"
  [[ -f "$cache_file" ]] || fail "expected calendar cache to be written"
  assert_json_field "$(cat "$cache_file")" "title" "Design review"
}

test_old_cache_files_are_pruned() {
  local workdir="$1"
  local cache_dir="$workdir/cache/next-event"

  mkdir -p "$workdir/bin" "$workdir/home" "$cache_dir"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\tlocation\n'
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"
  printf '{}\n' >"$cache_dir/agenda_2025-01-01_2025-02-01.json"
  printf '{}\n' >"$cache_dir/agenda_2027-01-01_2027-02-01.json"
  : >"$cache_dir/calendar.AbC123"
  : >"$cache_dir/next_event.kiOvJp"
  touch -d '10 days ago' "$cache_dir/agenda_2025-01-01_2025-02-01.json" \
    "$cache_dir/calendar.AbC123" "$cache_dir/next_event.kiOvJp"

  run_script "$workdir" gcalcli --json >/dev/null

  [[ ! -e "$cache_dir/agenda_2025-01-01_2025-02-01.json" ]] || fail "expected old agenda cache to be pruned"
  [[ ! -e "$cache_dir/calendar.AbC123" ]] || fail "expected stale temp file to be pruned"
  [[ ! -e "$cache_dir/next_event.kiOvJp" ]] || fail "expected legacy temp file to be pruned"
  [[ -e "$cache_dir/agenda_2027-01-01_2027-02-01.json" ]] || fail "expected recent agenda cache to be kept"
  [[ -e "$cache_dir/next_event.json" ]] || fail "expected next-event cache to be kept"
}

test_auto_falls_back_after_khal_parse_failure() {
  local workdir="$1"
  local json_output

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/khal" <<'FAKE_KHAL'
#!/usr/bin/env bash
printf '%s\n' 'not a structured khal record'
FAKE_KHAL
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
cat <<'EOF'
start_date	start_time	end_date	end_time	summary	location
2027-01-15	08:10	2027-01-15	08:40	Fallback review	Room 3
EOF
FAKE_GCALCLI
  chmod +x "$workdir/bin/khal" "$workdir/bin/gcalcli"

  json_output="$(run_script "$workdir" auto --json)"
  assert_json_field "$json_output" "title" "Fallback review"
  assert_json_field "$json_output" "end_epoch" "1800002400"
  assert_json_bool "$json_output" "healthy" "true"
}

test_khal_all_day_event_uses_explicit_format() {
  local workdir="$1"
  local json_output

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/khal" <<'FAKE_KHAL'
#!/usr/bin/env bash
expected='{start-long-full}{tab}{end-long-full}{tab}{uid}{tab}{title}{tab}{location}'
format=''
day_format='missing'
once=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --format)
      format="$2"
      shift 2
      ;;
    --day-format)
      day_format="$2"
      shift 2
      ;;
    --once)
      once=1
      shift
      ;;
    *)
      shift
      ;;
  esac
done
[[ "$format" == "$expected" && -z "$day_format" && "$once" == 1 && "${LC_ALL:-}" == "C" ]] || exit 64
printf '2027-01-16 00:00\t2027-01-17 00:00\tall-day-uid\tConference day\tHall A\n'
FAKE_KHAL
  chmod +x "$workdir/bin/khal"

  json_output="$(run_script "$workdir" khal --json)"
  assert_json_field "$json_output" "id" "all-day-uid"
  assert_json_field "$json_output" "title" "Conference day"
  assert_json_field "$json_output" "start_epoch" "1800057600"
  assert_json_field "$json_output" "end_epoch" "1800144000"
  assert_json_field "$json_output" "location" "Hall A"
}

test_missing_backend_end_normalizes_to_start() {
  local workdir="$1"
  local json_output

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\tlocation\n'
printf '2027-01-15\t08:10\t\t\tOpen-ended review\tRoom 4\n'
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"

  json_output="$(run_script "$workdir" gcalcli --json)"
  assert_json_field "$json_output" "start_epoch" "1800000600"
  assert_json_field "$json_output" "end_epoch" "1800000600"
}

test_date_only_gcalcli_rows_preserve_legacy_rendering() {
  local workdir="$1"
  local text_output blank_output json_output

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\tlocation\n'
printf '2027-01-16\t\t\t\tCompany holiday, Personal\tHQ Atrium\n'
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"

  text_output="$(run_script "$workdir" gcalcli)"
  [[ "$text_output" == "Company holiday at HQ Atrium" ]] || fail "expected legacy text output, got: $text_output"

  blank_output="$(run_script "$workdir" gcalcli --blank-when-empty)"
  [[ "$blank_output" == "Company holiday at HQ Atrium" ]] || fail "expected blank-when-empty to keep event text, got: $blank_output"
  json_output="$(run_script "$workdir" gcalcli --json)"
  assert_json_field "$json_output" "title" "Company holiday"
  assert_json_field "$json_output" "location" "HQ Atrium"
  assert_json_field "$json_output" "start_epoch" "1800057600"
  assert_json_field "$json_output" "end_epoch" "1800057600"
  assert_json_bool "$json_output" "healthy" "true"
}

test_control_characters_are_serialized_by_python_json() {
  local workdir="$1"
  local json_output title location

  title=$'Planning "A"\tB\rC\nD\\E'
  location=$'Room "2"\tEast\rWing\nDesk\\7'
  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
python3 - <<'PY'
import csv
import sys

writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
writer.writerow(["start_date", "start_time", "end_date", "end_time", "summary", "location"])
writer.writerow([
    "2027-01-15",
    "08:10",
    "2027-01-15",
    "08:40",
    'Planning "A"\tB\rC\nD\\E',
    'Room "2"\tEast\rWing\nDesk\\7',
])
PY
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"

  json_output="$(run_script "$workdir" gcalcli --json)"
  assert_json_field "$json_output" "title" "$title"
  assert_json_field "$json_output" "location" "$location"
  CALENDAR_JSON="$json_output" python3 - <<'PY'
import json
import os

record = json.loads(os.environ["CALENDAR_JSON"])
assert record["end_epoch"] > 0
PY
}

test_agenda_all_day_ends_at_local_midnight() {
  local workdir="$1"
  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\n'
printf '%s\t\t\t\tAll day\n' 2027-03-28 2027-03-29 2027-10-31
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"

  TZ=Europe/Berlin run_script "$workdir" gcalcli --agenda-json --from 2027-03-01 --to 2027-11-02 |
    python3 -c '
import json
import sys

events = json.load(sys.stdin)["events"]
hours = [(event["end_epoch"] - event["start_epoch"]) / 3600 for event in events]
assert hours == [23, 24, 25], hours
'
}

test_agenda_cache_supplies_next_event_and_retries_failures() {
  local workdir="$1"
  local json_output
  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HOME/calls"
[[ ! -e "$HOME/offline" ]] || exit 1
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\tlocation\n'
printf '2027-01-03\t10:00\t2027-01-03\t11:00\tPast\tOffice\n'
printf '2027-01-15\t08:10\t2027-01-15\t08:40\tReview\tHQ\n'
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"
  run_script "$workdir" gcalcli --agenda-json --from 2027-01-01 --to 2027-02-01 >/dev/null
  touch "$workdir/home/offline"
  json_output="$(run_script "$workdir" gcalcli --json)"
  assert_json_field "$json_output" title Review
  assert_json_field "$json_output" fetched_at 1800000000
  [[ "$(wc -l < "$workdir/home/calls")" == 1 ]] || fail "calendar overlap launched a second backend"

  # Forcing a cache miss simulates the next poll after the freshness window.
  json_output="$(NEXT_EVENT_CACHE_TTL_SECS=0 run_script "$workdir" gcalcli --json)"
  assert_json_bool "$json_output" healthy false
  [[ ! -e "$workdir/cache/next-event/next_event.json" ]] || fail "failure was cached as an event"
  rm "$workdir/home/offline"
  json_output="$(NEXT_EVENT_CACHE_TTL_SECS=0 run_script "$workdir" gcalcli --json)"
  assert_json_bool "$json_output" healthy true
  [[ "$(wc -l < "$workdir/home/calls")" == 3 ]] || fail "backend did not recover"
}

test_large_agenda_uses_in_process_dates() {
  local workdir="$1"
  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/date" <<'FAKE_DATE'
#!/usr/bin/env bash
echo date >>"$HOME/date.log"
exit 99
FAKE_DATE
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
printf 'start_date\tstart_time\tend_date\tend_time\tsummary\tlocation\tcalendar\tid\n'
for i in {1..3000}; do
  printf '2027-01-15\t08:10\t2027-01-15\t\tLarge agenda item\tRoom 2\tWork\t%s\n' "$i"
done
FAKE_GCALCLI
  cat >"$workdir/bin/khal" <<'FAKE_KHAL'
#!/usr/bin/env bash
printf '2027-03-28 00:00\t2027-03-29 00:00\tdst\tSpring\tHall\n'
printf '2027-10-31T02:30:00+02:00\t2027-10-31T02:30:00+01:00\tfold\tAutumn\tOffice\n'
printf '31.10.2027 19:45\t31.10.2027 20:45\tdotted\tEvening\tHall\n'
FAKE_KHAL
  chmod +x "$workdir/bin/date" "$workdir/bin/gcalcli" "$workdir/bin/khal"
  run_script "$workdir" gcalcli --agenda-json --from 2027-01-01 --to 2027-02-01 |
    python3 -c '
import json, sys
events = json.load(sys.stdin)["events"]
assert len(events) == 3000
assert all(e["end_epoch"] == e["start_epoch"] for e in events)
'
  TZ=Europe/Berlin run_script "$workdir" khal --agenda-json --from 2027-03-01 --to 2027-11-02 |
    python3 -c '
import json, sys
events = json.load(sys.stdin)["events"]
assert [e["all_day"] for e in events] == [True, False, False]
assert [e["end_epoch"] - e["start_epoch"] for e in events] == [23*3600, 3600, 3600]
'
  [[ ! -e "$workdir/home/date.log" ]] || fail "date utility was launched while parsing"
}

test_agenda_json_returns_sorted_deduplicated_events() {
  local workdir="$1"
  local json_output cache_file

  mkdir -p "$workdir/bin" "$workdir/home"
  cat >"$workdir/bin/gcalcli" <<'FAKE_GCALCLI'
#!/usr/bin/env bash
cat <<'EOF'
start_date	start_time	end_date	end_time	summary	location	calendar	id
2027-01-20	10:00	2027-01-20	11:00	Later review	Room 3	Work	later-id
2027-01-18		2027-01-19		Planning day		Personal	day-id
2027-01-20	10:00	2027-01-20	11:00	Duplicate	Room 4	Work	later-id
EOF
FAKE_GCALCLI
  chmod +x "$workdir/bin/gcalcli"

  json_output="$(run_script "$workdir" gcalcli --agenda-json --from 2027-01-01 --to 2027-02-01)"
  CALENDAR_JSON="$json_output" python3 - <<'PY'
import json
import os

payload = json.loads(os.environ["CALENDAR_JSON"])
assert payload["healthy"] is True
assert payload["empty"] is False
assert payload["range_start"] == "2027-01-01"
assert payload["range_end"] == "2027-02-01"
assert [event["id"] for event in payload["events"]] == ["day-id", "later-id"]
assert payload["events"][0]["all_day"] is True
assert payload["events"][0]["calendar"] == "Personal"
assert payload["events"][1]["title"] == "Duplicate"
PY

  cache_file="$workdir/cache/next-event/agenda_2027-01-01_2027-02-01.json"
  [[ -f "$cache_file" ]] || fail "expected range-keyed agenda cache"
}

main() {
  local tmpdir
  tmpdir="$(mktemp -d)"
  trap "rm -rf '$tmpdir'" EXIT

  case "${1:-all}" in
    gcalcli-contract)
      test_gcalcli_json_contract "$tmpdir/gcalcli-contract"
      ;;
    khal-fallback)
      test_auto_falls_back_after_khal_parse_failure "$tmpdir/khal-fallback"
      ;;
    khal-all-day)
      test_khal_all_day_event_uses_explicit_format "$tmpdir/khal-all-day"
      ;;
    missing-end)
      test_missing_backend_end_normalizes_to_start "$tmpdir/missing-end"
      ;;
    date-only-gcalcli)
      test_date_only_gcalcli_rows_preserve_legacy_rendering "$tmpdir/date-only-gcalcli"
      ;;
    control-characters)
      test_control_characters_are_serialized_by_python_json "$tmpdir/control-characters"
      ;;
    agenda-json)
      test_agenda_json_returns_sorted_deduplicated_events "$tmpdir/agenda-json"
      test_agenda_all_day_ends_at_local_midnight "$tmpdir/agenda-dst"
      test_large_agenda_uses_in_process_dates "$tmpdir/agenda-large"
      test_agenda_cache_supplies_next_event_and_retries_failures "$tmpdir/agenda-cache"
      ;;
    cache-prune)
      test_old_cache_files_are_pruned "$tmpdir/cache-prune"
      ;;
    all)
      test_gcalcli_json_contract "$tmpdir/gcalcli-contract"
      test_auto_falls_back_after_khal_parse_failure "$tmpdir/khal-fallback"
      test_khal_all_day_event_uses_explicit_format "$tmpdir/khal-all-day"
      test_missing_backend_end_normalizes_to_start "$tmpdir/missing-end"
      test_date_only_gcalcli_rows_preserve_legacy_rendering "$tmpdir/date-only-gcalcli"
      test_control_characters_are_serialized_by_python_json "$tmpdir/control-characters"
      test_agenda_json_returns_sorted_deduplicated_events "$tmpdir/agenda-json"
      test_agenda_all_day_ends_at_local_midnight "$tmpdir/agenda-dst"
      test_large_agenda_uses_in_process_dates "$tmpdir/agenda-large"
      test_agenda_cache_supplies_next_event_and_retries_failures "$tmpdir/agenda-cache"
      test_old_cache_files_are_pruned "$tmpdir/cache-prune"
      ;;
    *)
      fail "unknown test case: $1"
      ;;
  esac

  printf 'ok - next_event.sh structured calendar contract passed\n'
}

main "$@"

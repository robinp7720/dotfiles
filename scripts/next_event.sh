#!/usr/bin/env bash
# Keep the existing shell entry point. Querying, parsing and cache I/O share
# one interpreter, including for large agendas that cannot fit in argv.
exec python3 - "$@" <<'PY'
import argparse
import csv
import io
import json
import os
import subprocess
import tempfile
import time
from datetime import date, datetime, timedelta
from pathlib import Path


def query_date(value):
    try:
        return date.fromisoformat(value)
    except ValueError:
        # Keep the older CLI's relative date arguments. Backend records never
        # go through this path.
        parsed = subprocess.run(
            ["date", "-d", value, "+%F"], capture_output=True, text=True, timeout=2
        )
        if parsed.returncode:
            raise argparse.ArgumentTypeError(f"invalid date: {value}")
        return date.fromisoformat(parsed.stdout.strip())


parser = argparse.ArgumentParser(prog="next_event.sh", allow_abbrev=False)
parser.add_argument("--json", action="store_true")
parser.add_argument("--agenda-json", action="store_true")
parser.add_argument("--from", type=query_date, dest="start")
parser.add_argument("--to", type=query_date, dest="end")
parser.add_argument("--blank-when-empty", action="store_true")
args = parser.parse_args()
backend = os.getenv("CALENDAR_BACKEND") or "auto"
now = int(os.getenv("NEXT_EVENT_NOW_EPOCH") or time.time())
ttl = int(os.getenv("NEXT_EVENT_CACHE_TTL_SECS") or 120)
zone = os.getenv("TZ") or "/".join(time.tzname)
cache = Path(os.getenv("XDG_CACHE_HOME") or Path.home() / ".cache") / "next-event"
if args.agenda_json:
    if not (args.start and args.end):
        parser.error("--agenda-json requires --from and --to")
    if args.start >= args.end:
        parser.error("--to must be after --from")
    start, end = args.start.isoformat(), args.end.isoformat()
    cache_file = cache / f"agenda_{start}_{end}.json"
else:
    start, end = "now", "7d"
    cache_file = cache / "next_event.json"


def local_time(value):
    # A naive datetime resolves through the local timezone for that date.
    # An explicit UTC offset takes precedence, including during a repeated hour.
    value = value.strip()
    if value.endswith((" UTC", " GMT")):
        value = value[:-4] + "+00:00"
    try:
        return datetime.fromisoformat(value)
    except ValueError:
        # khal's longdatetimeformat is configurable even in the C locale.
        for fmt in ("%d.%m.%Y %H:%M", "%d %b %Y %H:%M", "%m/%d/%Y %H:%M",
                    "%Y-%m-%d %I:%M %p"):
            try:
                return datetime.strptime(value, fmt)
            except ValueError:
                pass
        raise


def epoch(value):
    stamp = int(value.timestamp())
    if value.tzinfo is None and datetime.fromtimestamp(stamp) != value.replace(microsecond=0):
        raise ValueError("nonexistent local time")
    return stamp


def khal_events(rows):
    for row in rows:
        if not row:
            continue
        start_value, end_value, uid, title, location = row
        first = local_time(start_value)
        last = local_time(end_value) if end_value else first
        if args.agenda_json and not end_value and len(start_value.strip()) == 10:
            last = first + timedelta(days=1)
        initial, final = epoch(first), epoch(last)
        yield {
            "id": uid or f"khal:{initial}:{title}", "title": title,
            "location": location or None, "calendar": None,
            "start_epoch": initial, "end_epoch": final,
            "all_day": first.time() == last.time() == datetime.min.time()
                       and last.date() > first.date(),
        }


def gcalcli_events(rows):
    header = [field.strip().lower() for field in next(rows, [])]
    for row in rows:
        if not row:
            continue
        row += [""] * max(0, len(header) - len(row), 6 - len(row))
        values = dict(zip(header, row))
        start_date = values.get("start_date", row[0])
        start_time = values.get("start_time", row[1])
        end_date = values.get("end_date", row[2])
        end_time = values.get("end_time", row[3])
        title = values.get("summary", values.get("title", row[4])).split(",", 1)[0]
        if not start_date:
            raise ValueError("gcalcli start date is missing")
        first = local_time(f"{start_date} {start_time}")
        initial = epoch(first)
        if end_time:
            final = epoch(local_time(f"{end_date or start_date} {end_time}"))
        elif args.agenda_json and end_date:
            final = max(initial, epoch(local_time(end_date)))
        elif args.agenda_json and not start_time:
            # Advance the local date before converting, even on 23/25-hour days.
            final = epoch(first + timedelta(days=1))
        else:
            final = initial
        yield {
            "id": values.get("id") or f"gcalcli:{initial}:{title}", "title": title,
            "location": values.get("location", row[5]) or None,
            "calendar": values.get("calendar") or None,
            "start_epoch": initial, "end_epoch": final, "all_day": not start_time,
        }


def query(provider):
    env = None
    if provider == "khal":
        command = ["khal", "list", "--format",
                   "{start-long-full}{tab}{end-long-full}{tab}{uid}{tab}{title}{tab}{location}",
                   "--day-format", "", "--once", start, end]
        env = dict(os.environ, LC_ALL="C")
    else:
        command = ["gcalcli", "--nocolor", "agenda", "--tsv", "--details=location",
                   "--details=calendar", "--details=id", start, end]
    # Keep CRs inside quoted TSV fields intact. No shell, environment or argv
    # round trip for backend data.
    raw = subprocess.run(command, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                         check=True, timeout=8).stdout
    rows = csv.reader(io.StringIO(raw.decode("utf-8"), newline=""), delimiter="\t")
    events = khal_events(rows) if provider == "khal" else gcalcli_events(rows)
    unique = {}
    for event in events:
        if not event["title"].strip() or event["end_epoch"] < event["start_epoch"]:
            raise ValueError("invalid event")
        # A recurring series uses one UID across multiple occurrences.
        unique[event["id"], event["start_epoch"]] = event
    return sorted(unique.values(), key=lambda event: (event["start_epoch"], event["title"], event["id"]))


def fetch():
    if backend not in ("auto", "khal", "gcalcli"):
        return {"healthy": False, "error": f"unsupported calendar backend: {backend}"}
    result = {"healthy": False, "error": "no supported calendar backend found"}
    for provider in (("khal", "gcalcli") if backend == "auto" else (backend,)):
        try:
            events = query(provider)
        except FileNotFoundError:
            if backend == "auto":
                continue
            result = {"healthy": False, "error": f"{provider} backend requested but not available"}
        except (OSError, subprocess.SubprocessError):
            result = {"healthy": False, "error": f"{provider} command failed"}
        except (ValueError, OverflowError, csv.Error):
            result = {"healthy": False, "error": f"failed to parse {provider} output"}
        else:
            result = {"healthy": True, "provider": provider, "fetched_at": now,
                      "backend": backend, "timezone": zone}
            if args.agenda_json:
                result.update(events=events, empty=not events, range_start=start, range_end=end)
            elif events:
                result.update(events[0])
            else:
                result.update(empty=True)
            if events:
                break
    return result


def read_cache(path):
    try:
        data = json.loads(path.read_text())
        if (data["healthy"] and data["backend"] == backend and data["timezone"] == zone
                and 0 <= now - data["fetched_at"] < ttl):
            return data
    except (OSError, ValueError, TypeError, KeyError):
        pass
    return None


def next_from_agenda():
    # A current month can answer the next-event query through its boundary.
    # Never infer an empty week from an incomplete range, or from khal alone
    # when auto selection would fall through to gcalcli for an empty week.
    today = date.fromtimestamp(now)
    first = today.replace(day=1)
    after = (first + timedelta(days=32)).replace(day=1)
    data = read_cache(cache / f"agenda_{first}_{after}.json")
    if not data or data.get("range_start") != str(first) or data.get("range_end") != str(after):
        return None
    until = datetime.fromtimestamp(now) + timedelta(days=7)
    until_epoch = int(until.timestamp())
    result = {key: data[key] for key in ("healthy", "provider", "fetched_at", "backend", "timezone")}
    for event in data["events"]:
        if event["start_epoch"] >= until_epoch:
            break
        if event["start_epoch"] >= now or event["end_epoch"] > now:
            result.update(event)
            return result
    if until.date() >= after or (backend == "auto" and data["provider"] == "khal"):
        return None
    return dict(result, empty=True)


def write_cache(data):
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=cache, prefix="calendar.", delete=False) as tmp:
        json.dump(data, tmp, ensure_ascii=False, separators=(",", ":"))
        tmp.write("\n")
    os.replace(tmp.name, cache_file)
    for path in cache.iterdir():
        name = path.name
        if name.startswith("agenda_") and name.endswith(".json"):
            age = 7 * 86400
        elif name.startswith(("calendar.", "next_event.")) and len(path.suffix) in (7, 9):
            age = 3600
        else:
            continue
        try:
            if time.time() - path.stat().st_mtime > age:
                path.unlink()
        except OSError:
            pass


def get_calendar():
    data = read_cache(cache_file)
    if not args.agenda_json:
        if data and not data.get("empty") and data["end_epoch"] <= now and data["start_epoch"] < now:
            data = None
        agenda = next_from_agenda()
        if agenda and (not data or data["fetched_at"] <= agenda["fetched_at"]):
            return agenda
    if data:
        return data
    data = fetch()
    if data["healthy"]:
        try:
            write_cache(data)
        except OSError:
            pass  # A read-only cache must not lose a successful backend response.
    return data


def eta(stamp):
    minutes = (max(stamp - now, 0) + 59) // 60
    if minutes >= 90:
        hours, rest = divmod(minutes, 60)
        return f"{hours}h" if not rest else f"{hours}h {rest}m"
    return f"{minutes} mins"


data = get_calendar()
provider = data.pop("provider", None)
data.pop("backend", None)
data.pop("timezone", None)
text = "" if args.blank_when_empty else "No upcoming events"
if args.agenda_json:
    if not data["healthy"]:
        data.update(range_start=start, range_end=end, events=[])
elif data["healthy"] and not data.get("empty"):
    text = data["title"]
    data.pop("calendar", None)
    all_day = data.pop("all_day")
    if provider == "gcalcli":
        if all_day:
            data["end_epoch"] = data["start_epoch"]
        else:
            text += f" in {eta(data['start_epoch'])}"
    if data["location"]:
        text += f" at {data['location']}"
    data["text"] = text

if args.agenda_json or args.json:
    print(json.dumps(data, ensure_ascii=False, separators=(",", ":")))
else:
    print(text)
PY

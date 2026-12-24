"""Aggregate complete ZSFPERF windows inside explicitly observed state ranges.

Usage: python Tools/Read-MountedProfiles.py LOG RANGES.json OUTPUT.json
Ranges: [{"label":"baseline_mounted", "state":"mounted", "start":"...",
          "end":"...", "exclude":[{"start":"...", "end":"...", "reason":"cook"}]}]
Times use the log's local clock. A menu or external cook is not inferred from
Lua timings; callers must bound/exclude those intervals from their observations.
"""
import argparse
import datetime as dt
import hashlib
import json
import re
from pathlib import Path

STAMP = r"\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?)\]"
EVENT = re.compile(STAMP + r"\s*\[Lua\]\s*ZSFPERF\|([^\[\r\n]+)")
HAZARD = re.compile(STAMP + r"[^\[\r\n]*?ZSF\|[^\r\n]*?\|event=("
                    r"helicopter_proxy_class_load_begin|helicopter_proxy_class_loaded|"
                    r"zoe_party_probe_inconclusive|zoe_observer_state|"
                    r"runtime_stopped|map_loading_started|map_loading_completed)\b")
TRANSITION_SCOPES = (
    "lifecycle:", "once:zsf_lifecycle_", "once:zsf_asset_warmup_start",
    "once:zsf_helicopter_partner_prepare",
)
PARTY = "once:zoe_party_observer"
MELEE = "once:zsf_zoe_melee_suppressor"


def fields(text):
    return dict(part.split("=", 1) for part in text.split("|") if "=" in part)


def stamp(text):
    return dt.datetime.fromisoformat(text)


def parse(raw):
    windows, current, run = [], {}, 0
    for match in EVENT.finditer(raw):
        event = fields(match[2])
        kind = event.get("event")
        if kind == "profiler_armed":
            run += 1
            current = {}
        elif kind == "window_begin":
            serial = int(event["serial"])
            end = stamp(match[1])
            duration = float(event["window_s"])
            current[serial] = {
                "run": run, "serial": serial, "end": end,
                "start": end - dt.timedelta(seconds=duration),
                "seconds": duration, "scopes": {}, "tallies": {},
                "complete": False,
            }
            windows.append(current[serial])
        elif kind in ("scope", "tally", "window_end"):
            window = current.get(int(event["serial"]))
            if window is None:
                continue
            if kind == "scope":
                window["scopes"][event["key"]] = {
                    "count": int(event["count"]),
                    "total_ms": float(event["total_ms"]),
                    "max_ms": float(event["max_ms"]),
                }
            elif kind == "tally":
                window["tallies"][event["name"]] = int(event["count"])
            else:
                window["complete"] = True
    hazards = [(stamp(match[1]), match[2]) for match in HAZARD.finditer(raw)]
    return windows, hazards


def summarize(windows, hazards, selection):
    start, end = stamp(selection["start"]), stamp(selection["end"])
    state = selection["state"]
    assert state in ("mounted", "active_ground", "active_partner_unconfirmed", "recalled", "ordinary_mount", "unknown")
    selected, excluded = [], []
    for window in windows:
        if window["end"] < start or window["start"] > end:
            continue
        reasons = []
        if not window["complete"]:
            reasons.append("incomplete_window")
        if window["start"] < start or window["end"] > end:
            reasons.append("crosses_selected_interval")
        for interval in selection.get("exclude", []):
            if window["end"] > stamp(interval["start"]) and window["start"] < stamp(interval["end"]):
                reasons.append("explicit:" + interval["reason"])
        for when, name in hazards:
            if window["start"] <= when <= window["end"]:
                reasons.append("transition_event:" + name)
        scopes, tallies = window["scopes"], window["tallies"]
        for key, value in scopes.items():
            if value["count"] and key.startswith(TRANSITION_SCOPES):
                reasons.append("transition_scope:" + key)
        party = scopes.get(PARTY, {}).get("count", 0)
        melee = scopes.get(MELEE, {}).get("count", 0)
        if state in ("mounted", "active_ground", "active_partner_unconfirmed") and melee == 0:
            reasons.append("no_active_zoe_samples")
        if state == "mounted" and party:
            reasons.append("party_scan_during_expected_mount")
        if state in ("recalled", "ordinary_mount") and melee:
            reasons.append("active_zoe_samples_during_expected_recall")
        if state in ("active_ground", "recalled", "ordinary_mount") and party == 0:
            reasons.append("no_party_samples")
        if state == "ordinary_mount" and tallies.get("party_controller_local_rider", 0) != party:
            reasons.append("mixed_controller_routes")
        if reasons:
            excluded.append({"run": window["run"], "serial": window["serial"], "reasons": sorted(set(reasons))})
        else:
            selected.append(window)
    seconds = sum(window["seconds"] for window in selected)
    scopes, tallies = {}, {}
    for window in selected:
        for key, value in window["scopes"].items():
            aggregate = scopes.setdefault(key, {"count": 0, "total_ms": 0, "max_ms": 0})
            aggregate["count"] += value["count"]
            aggregate["total_ms"] += value["total_ms"]
            aggregate["max_ms"] = max(aggregate["max_ms"], value["max_ms"])
        for name, count in window["tallies"].items():
            tallies[name] = tallies.get(name, 0) + count
    for value in scopes.values():
        value["avg_ms"] = round(value["total_ms"] / value["count"], 6) if value["count"] else None
        value["ms_per_second"] = round(value["total_ms"] / seconds, 6) if seconds else None
    melee_total = scopes.get(MELEE, {}).get("total_ms", 0)
    lookup_total = scopes.get("melee:asset_lookup", {}).get("total_ms", 0)
    return {
        "label": selection["label"], "state": state, "requested_interval": selection,
        "selected_windows": [{"run": w["run"], "serial": w["serial"], "start": w["start"].isoformat(),
                              "end": w["end"].isoformat()} for w in selected],
        "excluded_windows": excluded, "window_count": len(selected),
        "seconds": round(seconds, 3), "scopes": scopes, "tallies": tallies,
        "lookup_share_of_melee_percent": round(100 * lookup_total / melee_total, 4) if melee_total else None,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("ranges", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    data = args.log.read_bytes()
    windows, hazards = parse(data.decode("utf-8-sig", errors="replace"))
    ranges = json.loads(args.ranges.read_text(encoding="utf-8-sig"))
    report = {
        "source": str(args.log.resolve()), "source_sha256": hashlib.sha256(data).hexdigest().upper(),
        "timestamp_timezone": "log local clock (KST for these sessions)",
        "measurement": "Lua callback elapsed scopes using os.clock; not game frame time or FPS",
        "aggregation": "Weighted by invocation count; nested scopes overlap and must not be summed with parents",
        "missing_tallies": "An absent tally was not recorded; do not interpret absence as a measured zero",
        "selections": [summarize(windows, hazards, selection) for selection in ranges],
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    for selection in report["selections"]:
        print(json.dumps({"label": selection["label"], "windows": selection["window_count"],
                          "seconds": selection["seconds"], "lookup_share_percent": selection["lookup_share_of_melee_percent"],
                          "melee": selection["scopes"].get(MELEE), "party": selection["scopes"].get(PARTY)}, ensure_ascii=False))


if __name__ == "__main__":
    main()

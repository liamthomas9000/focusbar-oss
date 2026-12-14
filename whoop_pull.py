#!/usr/bin/env python3
"""Read the latest WHOOP scores. Never print health data or credentials."""
import math
import os
import sys
from urllib.error import HTTPError
from urllib.parse import urlencode

from focusbar_io import lock, now, read, request, save

STORE = "whoop.json"
OUT = "whoop.local.json"
BASE = "https://api.prod.whoop.com"


def credentials():
    stored = read(STORE, {})
    # A rotated token supersedes the original environment value.
    return {key: stored.get(key) or os.getenv("WHOOP_" + key.upper())
            for key in ("client_id", "client_secret", "refresh_token", "access_token")}


def authorize(config):
    if not config["refresh_token"]:
        return config["access_token"]
    form = {k: config[k] for k in ("client_id", "client_secret", "refresh_token")}
    form.update(grant_type="refresh_token", scope="offline")
    token = request(BASE + "/oauth/oauth2/token",
                    {"Content-Type": "application/x-www-form-urlencoded"},
                    urlencode(form).encode())
    if token.get("refresh_token"):
        stored = read(STORE, {})
        stored["refresh_token"] = token["refresh_token"]
        stored.pop("access_token", None)
        save(STORE, stored)
    return token["access_token"]


def get(path, token):
    records = request(BASE + "/developer/v2/" + path,
                      {"Authorization": "Bearer " + token})["records"]
    for row in records:
        if row and not row.get("nap"):
            return row
    raise ValueError("Missing record")


def number(value):
    if type(value) in (float, int) and math.isfinite(value) and value >= 0:
        return value
    return None


def parse(cycle, recovery, sleep):
    cs, rs, ss = (record.get("score") or {} for record in (cycle, recovery, sleep))
    stages = ss.get("stage_summary") or {}
    asleep = sum(number(stages.get("total_" + stage + "_sleep_time_milli")) or 0
                 for stage in ("light", "slow_wave", "rem"))
    strain = number(cs.get("strain"))
    score = number(rs.get("recovery_score"))
    if score is None and not asleep and strain is None:
        raise ValueError("No scores")
    return {"status": "ok", "checked": now(), "recovery": score,
            "sleep_hours": round(asleep / 3600000, 1) if asleep else None,
            "strain": round(strain, 1) if strain is not None else None,
            "sleep_end": sleep.get("end"), "cycle_start": cycle.get("start"),
            "hrv": number(rs.get("hrv_rmssd_milli")), "rhr": number(rs.get("resting_heart_rate")),
            "sleep_performance": number(ss.get("sleep_performance_percentage")),
            "steps": next(
                (v for v in (
                    number(cs.get("step_count")),
                    number(cycle.get("step_count")),
                    number(cycle.get("steps")),
                    number(cs.get("steps")),
                ) if v is not None),
                None,
            )}


def main():
    try:
        initial = credentials()
        if not (initial["access_token"] or initial["refresh_token"]):
            return 0
        with lock(".whoop.lock"):
            config = credentials()
            if config["refresh_token"] and not (config["client_id"] and config["client_secret"]):
                return 0
            if not (config["access_token"] or config["refresh_token"]):
                return 0
            try:
                token = authorize(config)
                data = parse(get("cycle?limit=1", token), get("recovery?limit=1", token),
                             get("activity/sleep?limit=5", token))
            except Exception as error:
                data = read(OUT, {})
                auth = isinstance(error, HTTPError) and error.code in (400, 401, 403)
                data.update(status="auth_failed" if auth else "incomplete_pull", failed_at=now())
            save(OUT, data)
            if data["status"] == "ok":
                return 0
    except Exception:
        pass
    print("WHOOP pull failed. Check the connection, credentials and file permissions.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

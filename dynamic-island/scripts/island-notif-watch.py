#!/usr/bin/env python3
"""
Watch session bus for org.freedesktop.Notifications.Notify calls.
Prints one JSON object per notification (sanitized) for Quickshell.
"""
import json
import re
import subprocess
import sys

# Notify(app_name, replaces_id, app_icon, summary, body, actions, hints, expire_timeout)
# dbus-monitor prints strings in order; first 4 string args after member=Notify
# are app, icon, summary, body (with uint32 between app and icon).


def clean_text(s: str, max_len: int = 120) -> str:
    if not s:
        return ""
    t = s.replace("\\n", "\n").replace('\\"', '"').replace("\\\\", "\\")
    t = re.sub(r"<[^>]*>", " ", t)
    t = re.sub(r"\x1b\[[0-9;]*[a-zA-Z]", "", t)
    t = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", "", t)
    t = re.sub(r"\s+", " ", t).strip()
    # Palette / OSC junk (e.g. []4;0;#rrggbb...)
    if len(re.findall(r"#[0-9a-fA-F]{3,8}", t)) >= 3 or re.search(r"\[\]\d+;", t):
        m = re.search(r"#[0-9a-fA-F]{6}", t)
        if m and m.start() > 8:
            t = t[: m.start()].strip()
        else:
            return ""
    letters = len(re.findall(r"[A-Za-z0-9\u00C0-\u024F]", t))
    if len(t) > 12 and letters / max(len(t), 1) < 0.25:
        return ""
    if len(t) > max_len:
        t = t[: max_len - 1] + "…"
    return t


def emit(strings: list[str]) -> None:
    app = clean_text(strings[0] if strings else "", 40)
    icon = strings[1] if len(strings) > 1 else ""
    # icon should be a name or path, not a novel
    if len(icon) > 120 or icon.count("#") > 2:
        icon = ""
    summary = clean_text(strings[2] if len(strings) > 2 else "", 80)
    body = clean_text(strings[3] if len(strings) > 3 else "", 120)

    # Drop pure palette dumps from "Local System Message Service" etc.
    if re.search(r"local system message", app, re.I) and not body and not summary:
        return
    if not summary and not body:
        return
    if not summary:
        summary, body = body, ""

    obj = {
        "appName": app or "Notification",
        "appIcon": icon,
        "summary": summary,
        "body": body,
    }
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main() -> int:
    cmd = [
        "dbus-monitor",
        "--session",
        "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
    ]
    try:
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
    except FileNotFoundError:
        print("dbus-monitor not found", file=sys.stderr)
        return 1

    strings: list[str] = []
    in_call = False
    uint_seen = 0
    emitted = False

    assert proc.stdout is not None
    for line in proc.stdout:
        line = line.rstrip("\n")

        if "member=Notify" in line and "Notifications" in line:
            in_call = True
            strings = []
            uint_seen = 0
            emitted = False
            continue

        if not in_call:
            continue

        m = re.match(r'\s*string\s+"(.*)"\s*$', line)
        if m:
            # Only keep the first 4 logical strings (app, icon, summary, body)
            if len(strings) < 4:
                strings.append(m.group(1))
            continue

        if re.match(r"\s*uint32\s+", line):
            uint_seen += 1
            continue

        if line.startswith("method ") or line.startswith("signal ") or line.startswith("error "):
            if strings and not emitted:
                emit(strings)
            in_call = "member=Notify" in line and "Notifications" in line
            strings = []
            uint_seen = 0
            emitted = False
            if in_call:
                continue
            continue

        # After body, actions array starts — emit once
        if len(strings) >= 4 and not emitted:
            if "array [" in line or re.match(r"\s*int32\s+", line) or "dict entry" in line:
                emit(strings)
                emitted = True
                in_call = False
                strings = []
                uint_seen = 0

    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(0)

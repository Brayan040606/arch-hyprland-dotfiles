#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/control-status.sh
# Devuelve el estado actual para ControlCenter.qml en una sola línea JSON.
# Portable (sin rutas ni hardware hardcodeados) y concurrente (~30 ms; sin
# timeout de 1 s en swaync-client al usar Notifications.qml nativo).
# -----------------------------------------------------------------------------
set -euo pipefail

python3 - <<'PY'
from concurrent.futures import ThreadPoolExecutor
import glob
import json
import os
import shutil
import subprocess


def run(cmd, timeout=0.35):
    try:
        return subprocess.check_output(
            cmd, stderr=subprocess.DEVNULL, text=True, timeout=timeout
        ).strip()
    except Exception:
        return ""


def read_brightness():
    for d in sorted(glob.glob("/sys/class/backlight/*")):
        try:
            with open(os.path.join(d, "brightness"), "r", encoding="utf-8") as fb:
                cur = int(fb.read().strip())
            with open(os.path.join(d, "max_brightness"), "r", encoding="utf-8") as fm:
                mx = int(fm.read().strip())
            if mx > 0:
                return max(0, min(100, round((cur * 100) / mx))), True
        except Exception:
            continue
    b_out = run(["brightnessctl", "-m"])
    if b_out:
        cols = b_out.splitlines()[0].split(",")
        if len(cols) >= 4 and cols[3].endswith("%"):
            try:
                return max(0, min(100, int(cols[3][:-1]))), True
            except Exception:
                pass
    return 0, False


has_recorder = shutil.which("wf-recorder") is not None

with ThreadPoolExecutor(max_workers=5) as ex:
    f_wifi = ex.submit(run, ["nmcli", "radio", "wifi"])
    f_bt = ex.submit(run, ["bluetoothctl", "show"])
    f_rec = ex.submit(run, ["pgrep", "-x", "wf-recorder"]) if has_recorder else None
    f_vol = ex.submit(run, ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
    f_media = ex.submit(
        run,
        ["playerctl", "metadata", "--format", "{{status}}|||{{title}}|||{{artist}}|||{{mpris:artUrl}}"],
    )
    bright, has_bright = read_brightness()

wifi_on = f_wifi.result().lower() == "enabled"
bt_on = any("Powered: yes" in line for line in f_bt.result().splitlines())
recording = bool(f_rec.result()) if f_rec is not None else False

vol = 0
muted = False
vol_out = f_vol.result()
if vol_out.startswith("Volume:"):
    parts = vol_out.split()
    try:
        vol = max(0, min(100, round(float(parts[1]) * 100)))
    except Exception:
        vol = 0
    muted = "[MUTED]" in vol_out

media_status = "Stopped"
media_title = "Sin reproducción"
media_artist = ""
media_art = ""
m_out = f_media.result()
if m_out:
    p = m_out.split("|||")
    media_status = p[0] if len(p) > 0 and p[0] else "Stopped"
    media_title = p[1] if len(p) > 1 and p[1] else "Sin título"
    media_artist = p[2] if len(p) > 2 else ""
    media_art = p[3] if len(p) > 3 else ""

print(json.dumps({
    "wifi": wifi_on,
    "bt": bt_on,
    "dnd": False,
    "recording": recording,
    "hasRecorder": has_recorder,
    "vol": vol,
    "muted": muted,
    "bright": bright,
    "hasBright": has_bright,
    "mediaStatus": media_status,
    "mediaTitle": media_title,
    "mediaArtist": media_artist,
    "mediaArt": media_art,
}, ensure_ascii=False))
PY

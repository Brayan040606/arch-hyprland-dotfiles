#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/control-status.sh
# Devuelve el estado actual para ControlCenter.qml en una sola línea JSON.
# Portable (sin rutas ni hardware hardcodeados).
# -----------------------------------------------------------------------------
set -euo pipefail

python3 - <<'PY'
import json
import shutil
import subprocess


def run(cmd, timeout=1.0):
    try:
        return subprocess.check_output(
            cmd, stderr=subprocess.DEVNULL, text=True, timeout=timeout
        ).strip()
    except Exception:
        return ""


# Wi-Fi
wifi_on = run(["nmcli", "radio", "wifi"]).lower() == "enabled"

# Bluetooth
bt_out = run(["bluetoothctl", "show"])
bt_on = any("Powered: yes" in line for line in bt_out.splitlines())

# DND (SwayNC)
dnd_on = run(["swaync-client", "-D"]).lower() == "true"

# Grabación / captura
has_recorder = shutil.which("wf-recorder") is not None
recording = False
if has_recorder:
    recording = bool(run(["pgrep", "-x", "wf-recorder"]))

# Volumen (wpctl)
vol = 0
muted = False
vol_out = run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
if vol_out.startswith("Volume:"):
    parts = vol_out.split()
    try:
        vol = max(0, min(100, round(float(parts[1]) * 100)))
    except Exception:
        vol = 0
    muted = "[MUTED]" in vol_out

# Brillo (brightnessctl)
bright = 0
has_bright = False
b_out = run(["brightnessctl", "-m"])
if b_out:
    cols = b_out.splitlines()[0].split(",")
    if len(cols) >= 4 and cols[3].endswith("%"):
        try:
            bright = max(0, min(100, int(cols[3][:-1])))
            has_bright = True
        except Exception:
            pass

# Multimedia (playerctl)
media_status = "Stopped"
media_title = "Sin reproducción"
media_artist = ""
media_art = ""
m_out = run(["playerctl", "metadata", "--format", "{{status}}|||{{title}}|||{{artist}}|||{{mpris:artUrl}}"])
if m_out:
    p = m_out.split("|||")
    media_status = p[0] if len(p) > 0 and p[0] else "Stopped"
    media_title = p[1] if len(p) > 1 and p[1] else "Sin título"
    media_artist = p[2] if len(p) > 2 else ""
    media_art = p[3] if len(p) > 3 else ""

print(json.dumps({
    "wifi": wifi_on,
    "bt": bt_on,
    "dnd": dnd_on,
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

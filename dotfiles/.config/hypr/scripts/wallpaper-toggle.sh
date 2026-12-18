#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/hypr/scripts/wallpaper-toggle.sh
# Pausa o reanuda el fondo animado de mpvpaper por IPC para ahorrar batería.
# Si mpvpaper no está corriendo, lo inicia automáticamente.
# -----------------------------------------------------------------------------
set -euo pipefail

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
SOCKET="${XDG_RUNTIME_DIR:-/tmp}/mpvpaper.sock"
START_SCRIPT="${CONFIG_HOME}/hypr/scripts/wallpaper-start.sh"

if ! pgrep -x mpvpaper >/dev/null 2>&1 || [[ ! -S "${SOCKET}" ]]; then
    if [[ -x "${START_SCRIPT}" ]]; then
        "${START_SCRIPT}"
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -u low -t 1800 "Fondo animado" "Iniciado"
        fi
    fi
    exit 0
fi

STATE="$(
    python3 - "${SOCKET}" <<'PY'
import json
import socket
import sys

sock_path = sys.argv[1]
with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
    s.settimeout(1.5)
    s.connect(sock_path)
    s.sendall(b'{"command": ["cycle", "pause"]}\n')
    s.sendall(b'{"command": ["get_property", "pause"], "request_id": 42}\n')
    buf = b""
    while True:
        chunk = s.recv(4096)
        if not chunk:
            break
        buf += chunk
        for line in buf.splitlines():
            try:
                msg = json.loads(line.decode("utf-8", errors="ignore"))
            except json.JSONDecodeError:
                continue
            if msg.get("request_id") == 42:
                print("paused" if msg.get("data") else "playing")
                sys.exit(0)
PY
)" || STATE=""

if command -v notify-send >/dev/null 2>&1; then
    case "${STATE}" in
        paused)
            notify-send -u low -t 1800 "Fondo animado" "Pausado (ahorro de batería)"
            ;;
        playing)
            notify-send -u low -t 1800 "Fondo animado" "Reanudado"
            ;;
    esac
fi

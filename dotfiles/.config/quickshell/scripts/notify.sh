#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/notify.sh
# Envía una notificación de escritorio usando notify-send si existe, o D-Bus
# (org.freedesktop.Notifications) con gdbus/swaync como fallback sin deps extra.
# -----------------------------------------------------------------------------
set -euo pipefail

TITLE="${1:-Pomodoro}"
BODY="${2:-Sesión completada}"

if command -v notify-send >/dev/null 2>&1; then
    exec notify-send -u normal -a "Quickshell" "${TITLE}" "${BODY}"
fi

if command -v gdbus >/dev/null 2>&1; then
    gdbus call --session \
        --dest org.freedesktop.Notifications \
        --object-path /org/freedesktop/Notifications \
        --method org.freedesktop.Notifications.Notify \
        "Quickshell" 0 "" "${TITLE}" "${BODY}" "[]" "{}" 6000 >/dev/null 2>&1 || true
fi

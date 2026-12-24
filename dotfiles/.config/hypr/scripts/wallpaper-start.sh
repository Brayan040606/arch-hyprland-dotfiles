#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/hypr/scripts/wallpaper-start.sh
# Inicia el fondo de pantalla animado en bucle infinito con mpvpaper usando
# aceleración por hardware y salida wildcard '*' (sin hardcodear monitores).
# -----------------------------------------------------------------------------
set -euo pipefail

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
VIDEO="${1:-${CONFIG_HOME}/hypr/wallpapers/ascii-atmosphere.mp4}"
SOCKET="${XDG_RUNTIME_DIR:-/tmp}/mpvpaper.sock"

if ! command -v mpvpaper >/dev/null 2>&1; then
    exit 0
fi

if [[ ! -f "${VIDEO}" ]]; then
    exit 0
fi

# Evita instancias duplicadas de fondos animados o estáticos
pkill -x hyprpaper >/dev/null 2>&1 || true
pkill -x mpvpaper >/dev/null 2>&1 || true
rm -f "${SOCKET}"

# -f: fork en segundo plano | -p -a max: auto-pausa al cubrir fondo o maximizar/fullscreen
# '*': aplica a cualquier monitor conectado (portabilidad según RULES.md)
exec mpvpaper -f -p -a max \
    -o "no-audio loop-file=inf hwdec=vaapi,auto-safe cache=no demuxer-max-bytes=8M demuxer-max-back-bytes=4M vd-lavc-dr=yes input-ipc-server=${SOCKET}" \
    '*' "${VIDEO}"

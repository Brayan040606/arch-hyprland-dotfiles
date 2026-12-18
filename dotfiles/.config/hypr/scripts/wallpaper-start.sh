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

# -f: fork en segundo plano | -p: auto-pausa si una ventana opaca oculta el fondo
# '*': aplica a cualquier monitor conectado (portabilidad según RULES.md)
exec mpvpaper -f -p \
    -o "no-audio loop hwdec=auto-safe input-ipc-server=${SOCKET}" \
    '*' "${VIDEO}"

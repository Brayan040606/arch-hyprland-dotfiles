#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/weather.sh
# Delega la consulta de ubicación dinámica (BeaconDB + fallback IP) y clima
# (Open-Meteo + BigDataCloud) al binario Rust qs-backend.
# -----------------------------------------------------------------------------
set -euo pipefail

exec "${HOME}/.local/bin/qs-backend" weather "$@"

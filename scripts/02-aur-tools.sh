#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# scripts/02-aur-tools.sh
#
#  - Compila e instala yay (AUR helper) si no está presente.
#  - Instala fuentes y herramientas del escritorio Hyprland.
#  - (Solo si hace falta) driver NVIDIA legacy 580xx desde AUR para Maxwell/Pascal.
#  - Bloque preparado para instalar Antigravity desde AUR (opt-in).
#
# Idempotente: yay/pacman con --needed y comprobaciones previas.
#
# Variables opcionales:
#   INSTALL_ANTIGRAVITY=1                 instala Antigravity desde AUR
#   ANTIGRAVITY_PKGS="antigravity"        paquete(s) AUR a instalar. Alternativas:
#                                         antigravity-ide, antigravity-cli
#   INSTALL_NVIDIA_LEGACY=1               instala nvidia-580xx-dkms sin preguntar
# -----------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

require_arch
require_non_root
require_sudo

# =============================================================================
log "1/4 AUR helper: yay"
if command -v yay >/dev/null 2>&1; then
    ok "yay ya está instalado ($(yay --version | head -n1))"
else
    pacman_install base-devel git
    BUILD_DIR="$(mktemp -d -t yay-build.XXXXXX)"
    trap 'rm -rf -- "${BUILD_DIR}"' EXIT
    git clone --depth 1 https://aur.archlinux.org/yay.git "${BUILD_DIR}/yay"
    (cd "${BUILD_DIR}/yay" && makepkg -si --noconfirm --needed)
    command -v yay >/dev/null 2>&1 || die "La instalación de yay falló."
    ok "yay compilado e instalado"
fi

# =============================================================================
log "2/4 Fuentes y herramientas del escritorio"

# rofi: desde rofi 2.0 el paquete oficial 'rofi' trae soporte Wayland nativo y
# 'rofi-wayland' dejó de ser necesario. Se usa rofi-wayland solo si sigue en los repos.
if pkg_installed rofi-wayland || pkg_installed rofi; then
    ROFI_PKG=""
    ok "rofi ya está instalado ($(pacman -Qq rofi-wayland rofi 2>/dev/null | head -n1))"
elif repo_has_pkg rofi-wayland; then
    ROFI_PKG=rofi-wayland
else
    ROFI_PKG=rofi
    warn "rofi-wayland no está en los repos; se instala 'rofi' (Wayland nativo desde 2.0)."
fi

DESKTOP_PKGS=(
    ttf-jetbrains-mono-nerd inter-font noto-fonts-emoji
    waybar hyprpaper mpvpaper hyprlock hypridle swaync
    quickshell cava
    grim slurp wl-clipboard
    # Extras usados por hyprland.lua: agente polkit y teclas multimedia.
    hyprpolkitagent playerctl
)
[[ -n ${ROFI_PKG} ]] && DESKTOP_PKGS+=("${ROFI_PKG}")

# Todos estos paquetes están en los repos oficiales; yay los resuelve igual que pacman.
yay -S --needed --noconfirm "${DESKTOP_PKGS[@]}"
ok "Instalado: ${DESKTOP_PKGS[*]}"

# Refresca la caché de fuentes (inofensivo si no hubo cambios).
fc-cache -f >/dev/null 2>&1 || true

# =============================================================================
log "3/4 Driver NVIDIA legacy (solo Maxwell/Pascal)"
detect_gpus
if (( HAS_NVIDIA == 1 )) && [[ $(nvidia_generation) == legacy580 ]]; then
    if pkg_installed nvidia-580xx-dkms; then
        ok "nvidia-580xx-dkms ya está instalado"
    elif [[ ${INSTALL_NVIDIA_LEGACY:-0} == 1 ]] || confirm "¿Instalar nvidia-580xx-dkms desde AUR para tu GPU Maxwell/Pascal?"; then
        LEGACY_PKGS=(nvidia-580xx-dkms nvidia-580xx-utils)
        multilib_enabled && LEGACY_PKGS+=(lib32-nvidia-580xx-utils)
        yay -S --needed "${LEGACY_PKGS[@]}"
        ok "Driver legacy instalado. Revisa el aviso NVIDIA de 01-base-gpu-audio.sh (modeset/mkinitcpio)."
    else
        warn "Driver legacy omitido. Sin él, la GPU NVIDIA no funcionará con el driver propietario."
    fi
else
    ok "No aplica en este equipo."
fi

# =============================================================================
log "4/4 Antigravity (opcional)"
# -----------------------------------------------------------------------------
# BLOQUE PREPARADO PARA ANTIGRAVITY EN ARCH
# Paquetes disponibles en AUR (mantenidos por la comunidad, no por Google):
#   antigravity       -> Google Antigravity 2.0 (plataforma multi-agente)
#   antigravity-ide   -> Antigravity IDE
#   antigravity-cli   -> CLI 'agy'
# Se instala SIN --noconfirm a propósito, para que revises el PKGBUILD.
# Uso:  INSTALL_ANTIGRAVITY=1 ./scripts/02-aur-tools.sh
#       INSTALL_ANTIGRAVITY=1 ANTIGRAVITY_PKGS="antigravity-ide antigravity-cli" ./scripts/02-aur-tools.sh
# -----------------------------------------------------------------------------
if [[ ${INSTALL_ANTIGRAVITY:-0} == 1 ]]; then
    read -r -a AG_PKGS <<<"${ANTIGRAVITY_PKGS:-antigravity}"
    AG_TO_INSTALL=()
    for p in "${AG_PKGS[@]}"; do
        if pkg_installed "$p"; then
            ok "$p ya está instalado"
        elif yay -Si --aur "$p" >/dev/null 2>&1; then
            AG_TO_INSTALL+=("$p")
        else
            warn "El paquete AUR '$p' no existe (¿cambió de nombre?). Búscalo con: yay -Ss antigravity"
        fi
    done
    if (( ${#AG_TO_INSTALL[@]} > 0 )); then
        yay -S --needed "${AG_TO_INSTALL[@]}"
        ok "Antigravity instalado: ${AG_TO_INSTALL[*]}"
    fi
else
    ok "Omitido. Actívalo con: INSTALL_ANTIGRAVITY=1 ./scripts/02-aur-tools.sh"
fi

# =============================================================================
printf '\n%s02-aur-tools.sh completado.%s\n' "$C_GREEN" "$C_RESET"
printf '  Siguiente paso:  stow --no-folding -R -v -t "$HOME" dotfiles\n\n'

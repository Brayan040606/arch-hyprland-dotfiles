#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# scripts/01-base-gpu-audio.sh
#
# Base gráfica + utilidades de laptop + microcódigo + drivers de GPU.
#  - Idempotente: puede ejecutarse varias veces sin efectos secundarios
#    (pacman --needed, systemctl enable, plantillas que no se sobrescriben).
#  - TODA la detección de hardware ocurre en tiempo de ejecución, en la
#    máquina Arch destino (lee /proc/cpuinfo y lspci).
#  - NUNCA modifica GRUB, /etc/mkinitcpio.conf ni particiones: solo avisa.
#
# Variables opcionales:
#   ENABLE_MULTILIB=1   habilita [multilib] sin preguntar (necesario para lib32-*)
#   SKIP_SERVICES=1     no habilita servicios systemd
# -----------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

require_arch
require_non_root
require_sudo

# --- Paquetes base solicitados ------------------------------------------------
BASE_PKGS=(
    # Compositor y terminal
    hyprland kitty xdg-desktop-portal-hyprland
    # Audio
    pipewire pipewire-pulse wireplumber
    # Bluetooth y red
    bluez bluez-utils networkmanager network-manager-applet
    # Laptop
    brightnessctl power-profiles-daemon
    # Dotfiles, snapshots y gestor de sesión
    stow snapper sddm
    # Necesarios para la detección y para 02-aur-tools.sh
    pciutils git base-devel polkit
)

# =============================================================================
log "1/6 Actualizando el sistema (pacman -Syu)"
sudo pacman -Syu --noconfirm
ok "Sistema actualizado"

# =============================================================================
log "2/6 Instalando base gráfica y utilidades de laptop"
if pkg_installed tlp; then
    warn "tlp está instalado y entra en conflicto con power-profiles-daemon: se omite power-profiles-daemon."
    BASE_PKGS=("${BASE_PKGS[@]/power-profiles-daemon/}")
fi
# Filtra entradas vacías que pudieran quedar tras la sustitución anterior.
mapfile -t BASE_PKGS < <(printf '%s\n' "${BASE_PKGS[@]}" | sed '/^$/d')
pacman_install "${BASE_PKGS[@]}"
ok "Paquetes base instalados"

# =============================================================================
log "3/6 Detectando CPU (/proc/cpuinfo)"
detect_cpu
UCODE_NEWLY_INSTALLED=0
if [[ -n ${UCODE_PKG} ]]; then
    ok "CPU detectada: ${CPU_VENDOR} -> ${UCODE_PKG}"
    if ! pkg_installed "${UCODE_PKG}"; then UCODE_NEWLY_INSTALLED=1; fi
    pacman_install "${UCODE_PKG}"
else
    warn "Fabricante de CPU no reconocido; no se instala microcódigo."
fi

# =============================================================================
log "4/6 Detectando GPU (lspci)"
detect_gpus
if [[ -z ${GPU_LINES} ]]; then
    warn "lspci no devolvió ninguna GPU. Se instalará solo mesa."
else
    printf '%s\n' "${GPU_LINES}" | sed 's/^/      /'
fi

GPU_PKGS=(mesa)
LIB32_PKGS=()
NVIDIA_STATUS="none"   # none | installed | legacy580 | unsupported

# Habilitar multilib solo si hace falta (lib32-*) y con confirmación.
ensure_multilib() {
    if multilib_enabled; then return 0; fi
    warn "El repositorio [multilib] no está habilitado (necesario para paquetes lib32-*)."
    if [[ ${ENABLE_MULTILIB:-0} == 1 ]] || confirm "¿Habilitar [multilib] en /etc/pacman.conf? (se crea copia de seguridad)"; then
        sudo cp -n /etc/pacman.conf /etc/pacman.conf.bak-bootstrap
        sudo sed -i '/^#[[:space:]]*\[multilib\]/{s/^#[[:space:]]*//;n;s/^#[[:space:]]*//}' /etc/pacman.conf
        sudo pacman -Syu --noconfirm
        multilib_enabled && ok "[multilib] habilitado" && return 0
        warn "No se pudo habilitar [multilib] automáticamente."
    fi
    warn "Se omiten los paquetes lib32-*."
    return 1
}

if (( HAS_INTEL == 1 )); then
    ok "GPU Intel detectada"
    GPU_PKGS+=(vulkan-intel intel-media-driver)
    LIB32_PKGS+=(lib32-mesa lib32-vulkan-intel)
fi

if (( HAS_AMD == 1 )); then
    ok "GPU AMD detectada"
    # Desde 2025 la aceleración VA-API/VDPAU de AMD va incluida en el paquete mesa.
    GPU_PKGS+=(vulkan-radeon)
    LIB32_PKGS+=(lib32-mesa lib32-vulkan-radeon)
fi

if (( HAS_NVIDIA == 1 )); then
    gen="$(nvidia_generation)"
    (( IS_HYBRID == 1 )) && ok "Gráficos HÍBRIDOS detectados (iGPU + NVIDIA)" || ok "GPU NVIDIA detectada"
    case "${gen}" in
        modern)
            # Arch sustituyó nvidia-dkms por nvidia-open-dkms (driver 590, dic-2025).
            # Se usa nvidia-dkms si aún existe en los repos; si no, su reemplazo oficial.
            if repo_has_pkg nvidia-dkms; then
                NVIDIA_KMOD=nvidia-dkms
            else
                NVIDIA_KMOD=nvidia-open-dkms
                warn "nvidia-dkms ya no está en los repos oficiales; se usa su reemplazo: nvidia-open-dkms"
            fi
            mapfile -t HEADERS < <(kernel_headers_for_installed_kernels)
            if (( ${#HEADERS[@]} == 0 )); then
                warn "No se detectó ningún kernel conocido; instalando linux-headers por defecto."
                HEADERS=(linux-headers)
            fi
            GPU_PKGS+=("${HEADERS[@]}" "${NVIDIA_KMOD}" nvidia-utils egl-wayland libva-nvidia-driver)
            LIB32_PKGS+=(lib32-nvidia-utils)
            NVIDIA_STATUS="installed"
            ;;
        legacy580)
            warn "GPU NVIDIA Maxwell/Pascal (GTX 9xx/10xx): los drivers oficiales ya no la soportan."
            warn "02-aur-tools.sh instalará nvidia-580xx-dkms desde AUR."
            mapfile -t HEADERS < <(kernel_headers_for_installed_kernels)
            if (( ${#HEADERS[@]} == 0 )); then
                warn "No se detectó ningún kernel conocido; instalando linux-headers por defecto."
                HEADERS=(linux-headers)
            fi
            GPU_PKGS+=("${HEADERS[@]}" egl-wayland)
            NVIDIA_STATUS="legacy580"
            ;;
        unsupported)
            warn "GPU NVIDIA demasiado antigua para el driver propietario: se usará nouveau (mesa)."
            GPU_PKGS+=(vulkan-nouveau)
            NVIDIA_STATUS="unsupported"
            ;;
    esac
fi

pacman_install "${GPU_PKGS[@]}"
ok "Drivers gráficos instalados: ${GPU_PKGS[*]}"

if (( ${#LIB32_PKGS[@]} > 0 )); then
    mapfile -t LIB32_PKGS < <(printf '%s\n' "${LIB32_PKGS[@]}" | sort -u)
    if ensure_multilib; then
        pacman_install "${LIB32_PKGS[@]}"
        ok "Paquetes de 32 bits instalados: ${LIB32_PKGS[*]}"
    fi
fi

# =============================================================================
log "5/6 Plantilla de variables Wayland para NVIDIA"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
NVIDIA_LUA="${HYPR_DIR}/nvidia.lua"

if [[ ${NVIDIA_STATUS} == installed || ${NVIDIA_STATUS} == legacy580 ]]; then
    if [[ -e ${NVIDIA_LUA} ]]; then
        ok "Ya existe ${NVIDIA_LUA}; no se sobrescribe."
    else
        mkdir -p "${HYPR_DIR}"
        if (( IS_HYBRID == 1 )); then
            GLX_PREFIX="-- "   # En híbridos se renderiza con la iGPU por defecto.
            HYBRID_NOTE="-- Laptop HÍBRIDA detectada: por defecto se renderiza con la iGPU (ahorra batería).
-- Descomenta las líneas de abajo SOLO si quieres forzar todo a la NVIDIA.
-- Para elegir la GPU que maneja las pantallas, revisa 'ls -l /dev/dri/by-path'
-- y ajusta AQ_DRM_DEVICES (la primera GPU de la lista es la principal)."
        else
            GLX_PREFIX=""
            HYBRID_NOTE="-- GPU NVIDIA dedicada (sin iGPU detectada)."
        fi
        cat >"${NVIDIA_LUA}" <<EOF
-- ~/.config/hypr/nvidia.lua
-- Generado por scripts/01-base-gpu-audio.sh el $(date -I).
-- hyprland.lua lo carga automáticamente mediante require("nvidia") si existe.
-- Este archivo es local de la máquina y está excluido de git (.gitignore).
-- Referencias: https://wiki.archlinux.org/title/NVIDIA
--              https://wiki.hypr.land/configuring/core/environment-variables/
${HYBRID_NOTE}

${GLX_PREFIX}hl.env("LIBVA_DRIVER_NAME", "nvidia")
${GLX_PREFIX}hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
hl.env("NVD_BACKEND", "direct")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- Opcional: GBM_BACKEND puede romper algunos navegadores; actívalo solo si lo necesitas.
-- hl.env("GBM_BACKEND", "nvidia-drm")

-- Opcional (híbridos): orden de GPUs para Aquamarine, p. ej. iGPU primero.
-- hl.env("AQ_DRM_DEVICES", "/dev/dri/card1:/dev/dri/card0")
EOF
        ok "Plantilla creada: ${NVIDIA_LUA}"
    fi
else
    ok "Sin driver propietario NVIDIA: no se crea plantilla."
fi

# =============================================================================
log "6/6 Habilitando servicios del sistema"
enable_service() {
    local svc="$1"
    if ! systemctl list-unit-files --no-legend "${svc}" 2>/dev/null | grep "^${svc}" >/dev/null; then
        warn "Servicio ${svc} no encontrado; se omite."
        return 0
    fi
    if systemctl is-enabled --quiet "${svc}" 2>/dev/null; then
        ok "${svc} ya estaba habilitado"
    else
        sudo systemctl enable "${svc}" && ok "${svc} habilitado"
    fi
}

if [[ ${SKIP_SERVICES:-0} == 1 ]]; then
    warn "SKIP_SERVICES=1: no se habilitan servicios."
else
    enable_service NetworkManager.service
    enable_service bluetooth.service
    pkg_installed power-profiles-daemon && enable_service power-profiles-daemon.service

    # Solo un gestor de sesión puede estar activo (display-manager.service).
    current_dm="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)"
    if [[ -n ${current_dm} && ${current_dm} != */sddm.service ]]; then
        warn "Ya hay otro gestor de sesión habilitado (${current_dm##*/}); no se toca. Cámbialo a mano si quieres SDDM."
    else
        enable_service sddm.service
    fi
fi
# PipeWire/WirePlumber se activan solos por socket en la sesión de usuario.

# =============================================================================
printf '\n%s======================================================================%s\n' "$C_GREEN" "$C_RESET"
printf '%s  01-base-gpu-audio.sh completado%s\n' "$C_BOLD" "$C_RESET"
printf '%s======================================================================%s\n' "$C_GREEN" "$C_RESET"

if [[ $(findmnt -no FSTYPE / 2>/dev/null || true) == btrfs ]]; then
    printf '\n  snapper instalado. Raíz en btrfs detectada; para crear la configuración:\n'
    printf '      sudo snapper -c root create-config /\n'
else
    printf '\n  snapper instalado, pero la raíz no es btrfs: no se configura.\n'
fi

if (( UCODE_NEWLY_INSTALLED == 1 )); then
    printf '\n  %s[microcódigo]%s Se instaló %s. Regenera el initramfs/GRUB para que se cargue\n' "$C_YELLOW" "$C_RESET" "${UCODE_PKG}"
    printf '  (pide confirmación antes según RULES.md):  sudo mkinitcpio -P  &&  sudo grub-mkconfig -o /boot/grub/grub.cfg\n'
fi

if (( HAS_NVIDIA == 1 )); then
    cmdline_ok="NO"; grub_ok="NO"; live_ok="desconocido (módulo no cargado)"
    grep -q 'nvidia_drm.modeset=1' /proc/cmdline 2>/dev/null && cmdline_ok="SÍ"
    grep -Eq '^GRUB_CMDLINE_LINUX(_DEFAULT)?=.*nvidia_drm\.modeset=1' /etc/default/grub 2>/dev/null && grub_ok="SÍ"
    [[ -r /sys/module/nvidia_drm/parameters/modeset ]] && live_ok="$(cat /sys/module/nvidia_drm/parameters/modeset)"

    printf '\n%s######################################################################%s\n' "$C_RED" "$C_RESET"
    printf '%s#  AVISO NVIDIA — ACCIÓN MANUAL NECESARIA (este script NO la realiza)  #%s\n' "$C_RED" "$C_RESET"
    printf '%s######################################################################%s\n' "$C_RED" "$C_RESET"
    cat <<EOF

  Estado detectado (solo lectura):
    - nvidia_drm.modeset=1 en /etc/default/grub : ${grub_ok}
    - nvidia_drm.modeset=1 en el arranque actual: ${cmdline_ok}
    - /sys/module/nvidia_drm/parameters/modeset : ${live_ok}

  1) Verifica que GRUB incluya el parámetro del kernel:
         sudoedit /etc/default/grub
         GRUB_CMDLINE_LINUX_DEFAULT="... nvidia_drm.modeset=1"
         sudo grub-mkconfig -o /boot/grub/grub.cfg

  2) Regenera el initramfs (y, si usas early KMS, añade
     nvidia nvidia_modeset nvidia_uvm nvidia_drm a MODULES en /etc/mkinitcpio.conf):
         sudo mkinitcpio -P

  3) Reinicia y comprueba:  cat /sys/module/nvidia_drm/parameters/modeset   (debe ser Y)

  Según RULES.md, pide confirmación explícita antes de tocar GRUB o mkinitcpio.
EOF
    if [[ ${NVIDIA_STATUS} == legacy580 ]]; then
        printf '\n  %sGPU Maxwell/Pascal: ejecuta 02-aur-tools.sh para instalar nvidia-580xx-dkms (AUR).%s\n' "$C_YELLOW" "$C_RESET"
    fi
    printf '\n'
fi

printf '  Siguiente paso:  ./scripts/02-aur-tools.sh\n\n'

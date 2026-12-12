# shellcheck shell=bash
# -----------------------------------------------------------------------------
# scripts/lib/common.sh
# Funciones compartidas por los scripts del bootstrap. Se carga con `source`.
#
# IMPORTANTE: toda la detección de hardware ocurre AQUÍ, en tiempo de
# ejecución, sobre la máquina Arch Linux destino. Nada está fijado en el repo.
# -----------------------------------------------------------------------------

# --- Salida con colores (solo si stdout es una terminal) ----------------------
if [[ -t 1 ]]; then
    C_RESET=$'\e[0m'; C_BOLD=$'\e[1m'
    C_BLUE=$'\e[1;34m'; C_GREEN=$'\e[1;32m'; C_YELLOW=$'\e[1;33m'; C_RED=$'\e[1;31m'
else
    C_RESET=''; C_BOLD=''; C_BLUE=''; C_GREEN=''; C_YELLOW=''; C_RED=''
fi
export C_RESET C_BOLD C_BLUE C_GREEN C_YELLOW C_RED

log()  { printf '%s==>%s %s%s%s\n' "$C_BLUE" "$C_RESET" "$C_BOLD" "$*" "$C_RESET"; }
ok()   { printf '  %s✔%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '  %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
die()  { printf '  %s✘%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }

# --- Comprobaciones previas ---------------------------------------------------
require_arch() {
    [[ -f /etc/arch-release ]] || die "Este script solo debe ejecutarse en Arch Linux."
}

require_non_root() {
    [[ ${EUID} -ne 0 ]] || die "Ejecuta el script como tu usuario normal (usa sudo internamente), no como root."
}

require_sudo() {
    command -v sudo >/dev/null 2>&1 || die "sudo no está instalado. Instálalo como root: pacman -S sudo"
    sudo -v || die "No se pudo obtener privilegios con sudo."
}

# confirm "Pregunta"  -> devuelve 0 si el usuario responde s/S/y/Y.
# En modo no interactivo (sin TTY) devuelve 1 (no).
confirm() {
    local reply
    [[ -t 0 ]] || return 1
    read -r -p "  ? $1 [s/N] " reply
    [[ ${reply} =~ ^[sSyY]$ ]]
}

# --- Utilidades de pacman -----------------------------------------------------
pkg_installed()   { pacman -Qq -- "$1" >/dev/null 2>&1; }
repo_has_pkg()    { pacman -Si -- "$1" >/dev/null 2>&1; }
multilib_enabled(){ grep -Eq '^[[:space:]]*\[multilib\]' /etc/pacman.conf; }

pacman_install() {
    # --needed hace que la instalación sea idempotente.
    sudo pacman -S --needed --noconfirm "$@"
}

# Imprime (una por línea) las cabeceras de los kernels instalados.
# Necesarias para cualquier driver *-dkms.
kernel_headers_for_installed_kernels() {
    local k
    for k in linux linux-lts linux-zen linux-hardened linux-rt linux-rt-lts; do
        if pkg_installed "$k"; then
            printf '%s-headers\n' "$k"
        fi
    done
    return 0
}

# --- Detección de CPU (en ejecución) ------------------------------------------
# Exporta CPU_VENDOR (intel|amd|unknown) y UCODE_PKG.
detect_cpu() {
    local vendor
    vendor="$(awk -F': *' '/^vendor_id/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || true)"
    case "${vendor}" in
        GenuineIntel) CPU_VENDOR=intel;   UCODE_PKG=intel-ucode ;;
        AuthenticAMD) CPU_VENDOR=amd;     UCODE_PKG=amd-ucode ;;
        *)            CPU_VENDOR=unknown; UCODE_PKG="" ;;
    esac
    export CPU_VENDOR UCODE_PKG
}

# --- Detección de GPU (en ejecución) ------------------------------------------
# Requiere lspci (paquete pciutils). Exporta:
#   GPU_LINES, HAS_INTEL, HAS_AMD, HAS_NVIDIA, IS_HYBRID
detect_gpus() {
    HAS_INTEL=0; HAS_AMD=0; HAS_NVIDIA=0; IS_HYBRID=0
    if ! command -v lspci >/dev/null 2>&1; then
        GPU_LINES=""
        warn "lspci no está disponible (instala pciutils)."
        export GPU_LINES HAS_INTEL HAS_AMD HAS_NVIDIA IS_HYBRID
        return 0
    fi
    GPU_LINES="$(lspci 2>/dev/null | grep -Ei 'vga compatible|3d controller|display controller' || true)"

    if grep -qi 'intel' <<<"${GPU_LINES}"; then HAS_INTEL=1; fi
    if grep -Eqi 'advanced micro devices|\bAMD\b|\bATI\b|radeon' <<<"${GPU_LINES}"; then HAS_AMD=1; fi
    if grep -qi 'nvidia' <<<"${GPU_LINES}"; then HAS_NVIDIA=1; fi
    if (( HAS_NVIDIA == 1 )) && (( HAS_INTEL == 1 || HAS_AMD == 1 )); then IS_HYBRID=1; fi

    export GPU_LINES HAS_INTEL HAS_AMD HAS_NVIDIA IS_HYBRID
}

# Clasifica la GPU NVIDIA por el nombre en clave que muestra lspci:
#   modern      -> Turing o posterior (TU/GA/AD/GB/GH...): drivers oficiales.
#   legacy580   -> Maxwell/Pascal/Volta (GM/GP/GV): solo nvidia-580xx-dkms (AUR).
#   unsupported -> Kepler o anterior (GK/GF/G8x...): usar nouveau.
nvidia_generation() {
    local line
    line="$(grep -i 'nvidia' <<<"${GPU_LINES:-}" | head -n1 || true)"
    if grep -Eq '\b(GM|GP|GV)[0-9]{3}' <<<"${line}"; then
        echo legacy580
    elif grep -Eq '\b(GK|GF)[0-9]{3}|\bG[0-9]{2}\b' <<<"${line}"; then
        echo unsupported
    else
        echo modern
    fi
}

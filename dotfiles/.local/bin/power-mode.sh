#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.local/bin/power-mode.sh
# Cambia automáticamente el perfil de energía, tasa de refresco y efectos de
# Hyprland según el estado del adaptador AC (sin polling: modo --watch con udevadm).
# Uso:
#   power-mode.sh            # detecta AC/batería y aplica una vez
#   power-mode.sh --battery  # fuerza modo batería (60 Hz, balanced sin tope 1.6 GHz, sin blur/sombra, detiene mpvpaper)
#   power-mode.sh --ac       # fuerza modo corriente (144 Hz, balanced, blur/sombra activos, restaura mpvpaper)
#   power-mode.sh --watch    # aplica al iniciar y escucha eventos udev power_supply
# -----------------------------------------------------------------------------
set -euo pipefail

detect_ac_online() {
    if [[ -r /sys/class/power_supply/ACAD/online ]]; then
        cat /sys/class/power_supply/ACAD/online
        return 0
    fi
    local ps_dir
    for ps_dir in /sys/class/power_supply/*; do
        [[ -r "${ps_dir}/type" && -r "${ps_dir}/online" ]] || continue
        if [[ "$(<"${ps_dir}/type")" == "Mains" ]]; then
            cat "${ps_dir}/online"
            return 0
        fi
    done
    echo "1"
}

hypr_is_ready() {
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1
}

apply_hypr_battery() {
    hypr_is_ready || return 0
    # Hyprland 0.57+ usa API Lua nativa (hyprctl keyword devuelve "unknown request")
    hyprctl eval 'hl.monitor({ output = "eDP-1", mode = "1920x1080@60", position = "0x0", scale = 1.5 })' >/dev/null || true
    hyprctl eval 'hl.config({ decoration = { blur = { enabled = false }, shadow = { enabled = false } } })' >/dev/null || true
}

apply_hypr_ac() {
    hypr_is_ready || return 0
    hyprctl eval 'hl.monitor({ output = "eDP-1", mode = "1920x1080@144", position = "0x0", scale = 1.5 })' >/dev/null || true
    hyprctl eval 'hl.config({ decoration = { blur = { enabled = true }, shadow = { enabled = true } } })' >/dev/null || true
}

apply_bt_battery() {
    command -v bluetoothctl >/dev/null 2>&1 || return 0
    local state_flag="${XDG_RUNTIME_DIR:-/tmp}/power-mode-bt-auto-off"
    local powered connected
    # Evitar `exit` temprano en awk bajo `set -o pipefail` (provocaría SIGPIPE)
    powered="$(bluetoothctl show 2>/dev/null | sed -r 's/\x1b\[[0-9;]*m//g' | awk '/Powered:/ {val=$2} END {print val}' || true)"
    if [[ "${powered}" == "yes" ]]; then
        connected="$(bluetoothctl devices Connected 2>/dev/null || true)"
        if [[ -z "${connected}" ]]; then
            if bluetoothctl power off >/dev/null 2>&1; then
                : > "${state_flag}"
            fi
        fi
    fi
}

apply_bt_ac() {
    command -v bluetoothctl >/dev/null 2>&1 || return 0
    local state_flag="${XDG_RUNTIME_DIR:-/tmp}/power-mode-bt-auto-off"
    if [[ -f "${state_flag}" ]]; then
        rm -f "${state_flag}"
        bluetoothctl power on >/dev/null 2>&1 || true
    fi
}

cleanup_mpvpaper_sockets() {
    local arg token sock_path
    for arg in "$@"; do
        [[ "${arg}" == *"input-ipc-server="* ]] || continue
        for token in ${arg}; do
            if [[ "${token}" == input-ipc-server=* ]]; then
                sock_path="${token#input-ipc-server=}"
                sock_path="${sock_path#\"}"
                sock_path="${sock_path%\"}"
                if [[ -n "${sock_path}" && -S "${sock_path}" ]]; then
                    rm -f "${sock_path}" || true
                fi
            fi
        done
    done
}

apply_mpvpaper_battery() {
    local state_file="${XDG_RUNTIME_DIR:-/tmp}/power-mode-mpvpaper.state"
    local uid pid cwd tmp_file saved_count=0
    local -a pids args sockets_args=()

    uid="$(id -u)"
    mapfile -t pids < <(pgrep -x -u "${uid}" mpvpaper 2>/dev/null || true)
    # Si mpvpaper no está corriendo, conservar cualquier marca previa sin sobrescribirla
    ((${#pids[@]} > 0)) || return 0

    tmp_file="$(mktemp "${state_file}.XXXXXX")" || return 0
    for pid in "${pids[@]}"; do
        [[ -r "/proc/${pid}/cmdline" ]] || continue
        args=()
        mapfile -d '' -t args < "/proc/${pid}/cmdline" || continue
        ((${#args[@]} > 0)) || continue
        [[ "${args[0]##*/}" == "mpvpaper" ]] || continue
        cwd="$(readlink -f "/proc/${pid}/cwd" 2>/dev/null || printf '%s' "${HOME}")"
        # Formato binario NUL-delimitado: <argc>\0<cwd>\0<arg0>\0<arg1>\0...
        if printf '%s\0' "${#args[@]}" "${cwd}" "${args[@]}" >> "${tmp_file}"; then
            saved_count=$((saved_count + 1))
            sockets_args+=("${args[@]}")
        fi
    done

    if ((saved_count == 0)); then
        rm -f "${tmp_file}"
        return 0
    fi

    if ! mv -f "${tmp_file}" "${state_file}"; then
        rm -f "${tmp_file}"
        return 0
    fi

    pkill -x -u "${uid}" mpvpaper >/dev/null 2>&1 || true
    local i
    for ((i = 0; i < 20; i++)); do
        pgrep -x -u "${uid}" mpvpaper >/dev/null 2>&1 || break
        sleep 0.1
    done
    if pgrep -x -u "${uid}" mpvpaper >/dev/null 2>&1; then
        pkill -KILL -x -u "${uid}" mpvpaper >/dev/null 2>&1 || true
    fi

    cleanup_mpvpaper_sockets "${sockets_args[@]}"
}

apply_mpvpaper_ac() {
    local state_file="${XDG_RUNTIME_DIR:-/tmp}/power-mode-mpvpaper.state"
    [[ -f "${state_file}" ]] || return 0

    local uid
    uid="$(id -u)"
    if pgrep -x -u "${uid}" mpvpaper >/dev/null 2>&1; then
        rm -f "${state_file}"
        return 0
    fi

    local argc cwd arg i launched=0
    local -a args
    while IFS= read -r -d '' argc; do
        IFS= read -r -d '' cwd || break
        [[ "${argc}" =~ ^[0-9]+$ ]] && ((argc > 0)) || break
        args=()
        for ((i = 0; i < argc; i++)); do
            IFS= read -r -d '' arg || break 2
            args+=("${arg}")
        done
        [[ "${args[0]##*/}" == "mpvpaper" ]] || continue
        command -v "${args[0]}" >/dev/null 2>&1 || continue
        [[ -d "${cwd}" ]] || cwd="${HOME}"
        cleanup_mpvpaper_sockets "${args[@]}"

        # setsid -f desacopla sesión/PGID (evita SIGHUP al salir del invocador) y
        # --scope aísla el cgroup (evita que reiniciar power-mode-watcher.service mate a mpvpaper)
        if command -v setsid >/dev/null 2>&1 && command -v systemd-run >/dev/null 2>&1 && [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then
            (
                cd "${cwd}" || exit 0
                setsid -f systemd-run --user --quiet --scope -- "${args[@]}" </dev/null >/dev/null 2>&1
            )
        elif command -v setsid >/dev/null 2>&1; then
            (
                cd "${cwd}" || exit 0
                setsid -f "${args[@]}" </dev/null >/dev/null 2>&1
            )
        else
            (
                cd "${cwd}" || exit 0
                nohup "${args[@]}" </dev/null >/dev/null 2>&1 &
            )
        fi
        launched=$((launched + 1))
    done < "${state_file}"

    rm -f "${state_file}"
    if ((launched > 0)); then
        sleep 0.2
    fi
}

apply_mode() {
    local mode="$1"
    case "${mode}" in
        battery|0)
            if command -v powerprofilesctl >/dev/null 2>&1; then
                # balanced baja a 800 MHz en reposo pero permite ráfagas de 4.3 GHz al abrir apps
                # (power-saver estrangulaba el i5-11400H a ~1.6 GHz)
                powerprofilesctl set balanced >/dev/null 2>&1 || true
            fi
            apply_hypr_battery
            apply_bt_battery
            apply_mpvpaper_battery
            ;;
        ac|1)
            if command -v powerprofilesctl >/dev/null 2>&1; then
                powerprofilesctl set balanced >/dev/null 2>&1 || true
            fi
            apply_hypr_ac
            apply_bt_ac
            apply_mpvpaper_ac
            ;;
        *)
            echo "Uso: $0 [--battery|--ac|--watch]" >&2
            exit 1
            ;;
    esac
}

watch_events() {
    local current last=""
    current="$(detect_ac_online)"
    apply_mode "${current}"
    last="${current}"

    # Espera bloqueante sobre eventos udev (0% CPU en reposo, sin polling)
    udevadm monitor --udev --subsystem-match=power_supply | while IFS= read -r line; do
        [[ "${line}" == *"change"* || "${line}" == *"add"* || "${line}" == *"remove"* ]] || continue
        current="$(detect_ac_online)"
        if [[ "${current}" != "${last}" ]]; then
            apply_mode "${current}"
            last="${current}"
        fi
    done
}

case "${1:-auto}" in
    --battery|battery)
        apply_mode battery
        ;;
    --ac|ac)
        apply_mode ac
        ;;
    --watch|watch)
        watch_events
        ;;
    auto|"")
        apply_mode "$(detect_ac_online)"
        ;;
    *)
        echo "Uso: $0 [--battery|--ac|--watch]" >&2
        exit 1
        ;;
esac

-- -----------------------------------------------------------------------------
-- dotfiles/.config/hypr/hyprland.lua
-- Configuración vigente de Hyprland (0.57+, sintaxis Lua nativa).
-- Nota: desde Hyprland 0.57, el formato legacy hyprland.conf fue eliminado;
-- Arch Linux instala Hyprland >= 0.57 y lee únicamente ~/.config/hypr/hyprland.lua.
-- Valida siempre cambios con: hyprctl configerrors
-- -----------------------------------------------------------------------------

-- ============================ MONITORES ======================================
-- Modo automático: resolución preferida, posición y escala automáticas.
hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = "auto",
})

-- ============================ VARIABLES DE ENTORNO ===========================
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("SDL_VIDEODRIVER", "wayland")
hl.env("CLUTTER_BACKEND", "wayland")
-- -- -- hl.env("AQ_DRM_DEVICES", "/dev/dri/by-path/pci-0000:00:02.0-card:/dev/dri/by-path/pci-0000:01:00.0-card")

-- ============================ MÓDULO OPCIONAL NVIDIA =========================
-- Carga ~/.config/hypr/nvidia.lua solo si existe (generado en equipos NVIDIA
-- por scripts/01-base-gpu-audio.sh). En equipos Intel/AMD se omite sin error.
do
    local config_home = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
    local nvidia_path = config_home .. "/hypr/nvidia.lua"
    local f = io.open(nvidia_path, "r")
    if f then
        f:close()
        require("nvidia")
    end
end

-- ============================ PROGRAMAS ======================================
local terminal = "kitty"
local menu = "rofi -show drun"
local lockscreen = "hyprlock"

-- ============================ AUTOSTART ======================================
-- Se ejecuta una sola vez al iniciar Hyprland (no se duplica en hyprctl reload).
hl.on("hyprland.start", function()
    -- Reemplazados por módulos nativos de Quickshell (descomenta para revertir en 1 línea):
    -- hl.exec_cmd("waybar")
    -- hl.exec_cmd("swaync")
    -- hl.exec_cmd("nm-applet --indicator")
    -- hl.exec_cmd("systemctl --user start hyprpolkitagent.service || /usr/lib/hyprpolkitagent/hyprpolkitagent")
    -- Reemplazado por Wallpaper.qml (shader GLSL nativo en Quickshell).
    -- Descomenta este bloque para revertir en 1 paso a mpvpaper/hyprpaper:
    -- hl.exec_cmd(
    --     'if command -v mpvpaper >/dev/null 2>&1 && [ -x "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/wallpaper-start.sh" ]; then '
    --         .. '"${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/wallpaper-start.sh"; '
    --         .. 'elif [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprpaper.conf" ]; then '
    --         .. "hyprpaper; fi"
    -- )
    hl.exec_cmd('[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hypridle.conf" ] && hypridle')
    hl.exec_cmd("command -v qs >/dev/null 2>&1 && __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json qs -n -d")
end)

-- ============================ APARIENCIA Y LAYOUT ============================
hl.config({
    general = {
        gaps_in = 5,
        gaps_out = 12,
        border_size = 1,
        col = {
            active_border = { colors = { "rgba(eef3fbcc)", "rgba(8c98aa66)", "rgba(dce4f0aa)" }, angle = 38 },
            inactive_border = "rgba(d7e1f01c)",
        },
        resize_on_border = true,
        allow_tearing = false,
        layout = "dwindle",
    },
    decoration = {
        rounding = 14,
        rounding_power = 2,
        active_opacity = 1.0,
        inactive_opacity = 0.97,
        shadow = {
            enabled = true,
            range = 16,
            render_power = 3,
            color = 0xa605070b,
        },
        blur = {
            enabled = true,
            size = 5,
            passes = 2,
            new_optimizations = true,
            xray = true,
            vibrancy = 0.14,
        },
    },
    animations = {
        enabled = true,
    },
    dwindle = {
        preserve_split = true,
    },
    master = {
        new_status = "master",
    },
    misc = {
        force_default_wallpaper = 0,
        disable_hyprland_logo = true,
    },
})

-- ============================ ANIMACIONES ====================================
hl.curve("obsidianOut", { type = "bezier", points = { { 0.12, 1 }, { 0.24, 1 } } })
hl.curve("obsidianGlide", { type = "bezier", points = { { 0.18, 1 }, { 0.30, 1 } } })
hl.curve("obsidianQuick", { type = "bezier", points = { { 0.20, 0 }, { 0.15, 1 } } })

hl.animation({ leaf = "global", enabled = true, speed = 3.8, bezier = "obsidianOut" })
hl.animation({ leaf = "border", enabled = true, speed = 2.4, bezier = "obsidianOut" })
hl.animation({ leaf = "windows", enabled = true, speed = 2.0, bezier = "obsidianOut" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 1.8, bezier = "obsidianOut", style = "popin 94%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 1.4, bezier = "obsidianQuick", style = "popin 95%" })
hl.animation({ leaf = "windowsMove", enabled = true, speed = 1.9, bezier = "obsidianOut" })
hl.animation({ leaf = "fade", enabled = true, speed = 1.6, bezier = "obsidianQuick" })
hl.animation({ leaf = "layers", enabled = true, speed = 1.5, bezier = "obsidianOut", style = "fade" })
hl.animation({ leaf = "layersIn", enabled = true, speed = 1.5, bezier = "obsidianOut", style = "fade" })
hl.animation({ leaf = "layersOut", enabled = true, speed = 1.2, bezier = "obsidianQuick", style = "fade" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 2.2, bezier = "obsidianGlide", style = "slide" })

-- ============================ ENTRADA Y TOUCHPAD =============================
hl.config({
    input = {
        kb_layout = "latam", -- Ajusta a "latam" o "es" si usas teclado en español
        follow_mouse = 1,
        sensitivity = 0,
        touchpad = {
            natural_scroll = true,
            tap_to_click = true,
            disable_while_typing = true,
        },
    },
})

-- Gestos 1:1 de touchpad (sintaxis vigente Hyprland >= 0.55)
hl.gesture({
    fingers = 3,
    direction = "horizontal",
    action = "workspace",
})

-- ============================ ATAJOS DE TECLADO ==============================
local mainMod = "SUPER"

-- Esenciales
hl.bind(mainMod .. " + Q", hl.dsp.exec_cmd(terminal), { description = "Abrir terminal (kitty)" })
hl.bind(mainMod .. " + space", hl.dsp.exec_cmd(menu), { description = "Lanzador de aplicaciones (rofi)" })
hl.bind(mainMod .. " + C", hl.dsp.window.close(), { description = "Cerrar ventana activa" })
hl.bind(mainMod .. " + M", hl.dsp.exit(), { description = "Salir de Hyprland" })

-- Gestión de ventanas y utilidades
hl.bind(mainMod .. " + V", hl.dsp.window.float({ action = "toggle" }), { description = "Alternar flotante" })
hl.bind(mainMod .. " + D", hl.dsp.exec_cmd("qs ipc call dashboard toggle"), { description = "Alternar dashboard (Quickshell)" })
hl.bind(mainMod .. " + X", hl.dsp.exec_cmd("qs ipc call control toggle"), { description = "Alternar centro de control (Quickshell)" })
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd("qs ipc call cava toggle"), { description = "Alternar visualizador de audio (cava)" })
hl.bind(mainMod .. " + I", hl.dsp.exec_cmd("qs ipc call aichat toggle"), { description = "Alternar chat IA (Quickshell)" })
hl.bind(mainMod .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }), { description = "Pantalla completa" })
hl.bind(mainMod .. " + J", hl.dsp.layout("togglesplit"), { description = "Alternar orientación dwindle" })
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd(lockscreen), { description = "Bloquear pantalla" })
hl.bind(mainMod .. " + W", hl.dsp.exec_cmd('${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/wallpaper-toggle.sh'), { description = "Pausar o reanudar fondo animado" })
-- Reemplazado por Notifications.qml nativo (para revertir con swaync: hl.dsp.exec_cmd("swaync-client -t -sw"))
hl.bind(mainMod .. " + N", hl.dsp.exec_cmd("qs ipc call notifications toggle"), { description = "Panel de notificaciones (Quickshell)" })
local screenshot_area = 'grim -g "$(slurp)" - | wl-copy'
hl.bind("Print", hl.dsp.exec_cmd(screenshot_area), { description = "Captura de región al portapapeles" })
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd(screenshot_area), { description = "Captura de región al portapapeles" })

-- Mover foco con flechas
hl.bind(mainMod .. " + left", hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + up", hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + down", hl.dsp.focus({ direction = "down" }))

-- Cambiar de workspace (SUPER + 1..0) y mover ventana (SUPER + SHIFT + 1..0)
for i = 1, 10 do
    local key = i % 10
    hl.bind(mainMod .. " + " .. key, hl.dsp.focus({ workspace = i }))
    hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end

-- Workspace especial (scratchpad)
hl.bind(mainMod .. " + S", hl.dsp.workspace.toggle_special("scratchpad"))
hl.bind(mainMod .. " + ALT + S", hl.dsp.window.move({ workspace = "special:scratchpad" }), { description = "Mover ventana al scratchpad" })

-- Cambiar workspace con rueda del ratón y mover/redimensionar ventanas
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }))
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- ============================ TECLAS MULTIMEDIA ==============================
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"), { locked = true, repeating = true })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })

-- ============================ REGLAS DE VENTANA ==============================
hl.window_rule({
    name = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

hl.window_rule({
    name = "fix-xwayland-drags",
    match = {
        class = "^$",
        title = "^$",
        xwayland = true,
        float = true,
        fullscreen = false,
        pin = false,
    },
    no_focus = true,
})

hl.window_rule({
    name = "float-qs-nmtui",
    match = { class = "^qs-nmtui$" },
    float = true,
})

-- ============================ REGLAS DE CAPA =================================
hl.layer_rule({
    name = "blur-rofi",
    match = { namespace = "rofi" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-waybar",
    match = { namespace = "waybar" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-bar",
    match = { namespace = "qs-bar" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-dashboard",
    match = { namespace = "qs-dashboard" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-control",
    match = { namespace = "qs-control" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-aichat",
    match = { namespace = "qs-aichat" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-notifications",
    match = { namespace = "qs-notifications" },
    blur = true,
    ignore_alpha = 0.2,
})

hl.layer_rule({
    name = "blur-qs-polkit",
    match = { namespace = "qs-polkit" },
    blur = true,
    ignore_alpha = 0.2,
})

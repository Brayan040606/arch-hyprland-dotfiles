# Arch Linux + Hyprland (Reproducible Laptop Bootstrap)

Repositorio reproducible para configurar una laptop recién instalada con **Arch Linux + Hyprland**, detección automática de hardware en tiempo de ejecución (CPU Intel/AMD y GPU Intel, AMD o híbrida NVIDIA) y gestión de dotfiles con **GNU Stow**.

## Guía rápida desde la TTY de Arch (5 comandos)

Asegúrate de tener conexión a red y haber iniciado sesión con tu usuario normal (con permisos `sudo`):

```bash
sudo pacman -Syu --needed --noconfirm git
git clone https://github.com/<TU_USUARIO>/<TU_REPO>.git ~/arch-hyprland-dotfiles
cd ~/arch-hyprland-dotfiles
./scripts/01-base-gpu-audio.sh && ./scripts/02-aur-tools.sh
stow --no-folding -R -v -t "$HOME" dotfiles
```

> **Si tienes GPU NVIDIA:** al terminar `01-base-gpu-audio.sh`, lee el aviso en rojo para verificar `nvidia_drm.modeset=1` en GRUB, regenerar el initramfs (`sudo mkinitcpio -P`) y reiniciar antes de entrar a Hyprland.

## Estructura del repositorio

```text
.
├── scripts/
│   ├── lib/common.sh          # Helpers compartidos y detección dinámica de CPU/GPU
│   ├── 01-base-gpu-audio.sh   # Base gráfica, audio PipeWire, utilidades de laptop, ucode y drivers GPU
│   └── 02-aur-tools.sh        # Compila yay, instala fuentes, waybar, rofi, hypr*, swaync y bloque Antigravity
├── dotfiles/                  # Paquete GNU Stow (se enlaza directo a $HOME)
│   └── .config/
│       ├── hypr/hyprland.lua  # Configuración Hyprland 0.57+ (Lua) + carga modular de nvidia.lua
│       ├── kitty/kitty.conf   # Terminal oscura minimalista (JetBrainsMono Nerd Font)
│       ├── waybar/            # config.jsonc + style.css (workspaces, reloj, brillo, audio, red, batería)
│       └── rofi/config.rasi   # Lanzador oscuro a juego (Rofi 2.x Wayland nativo)
├── RULES.md                   # Reglas operativas en local dentro de Arch Linux
├── README.md
└── .gitignore
```

## Notas técnicas vigentes (Arch Linux 2026)

- **Hyprland 0.57+ (`hyprland.lua`):** Hyprland eliminó el soporte para el formato legacy `hyprland.conf` en la versión 0.57. Este repositorio usa directamente `dotfiles/.config/hypr/hyprland.lua` con la API Lua vigente (`hl.config`, `hl.bind`, `hl.gesture`, `hl.window_rule`, `hl.monitor`).
- **NVIDIA en Arch Linux:** el script `01-base-gpu-audio.sh` detecta la generación de tu GPU mediante `lspci` en tiempo de ejecución:
  - **Turing o posterior (GTX 16xx / RTX 20xx+):** instala `nvidia-open-dkms` (reemplazo oficial de `nvidia-dkms` en Arch desde la rama 590), `nvidia-utils`, `lib32-nvidia-utils`, `egl-wayland`, `libva-nvidia-driver` y cabeceras de kernel.
  - **Maxwell / Pascal (GTX 9xx / 10xx):** `02-aur-tools.sh` ofrece instalar `nvidia-580xx-dkms` desde AUR.
  - **Gráficos híbridos (iGPU + NVIDIA):** genera `~/.config/hypr/nvidia.lua` (local, ignorado por git) priorizando la iGPU para ahorrar batería.
- **Rofi en Wayland:** desde Rofi 2.0 el paquete oficial `rofi` incluye soporte Wayland nativo y reemplazó a `rofi-wayland`. `02-aur-tools.sh` lo resuelve automáticamente.
- **Instalar Antigravity (opcional):**
  ```bash
  INSTALL_ANTIGRAVITY=1 ./scripts/02-aur-tools.sh
  # O elegir paquetes concretos (antigravity, antigravity-ide, antigravity-cli):
  INSTALL_ANTIGRAVITY=1 ANTIGRAVITY_PKGS="antigravity-ide antigravity-cli" ./scripts/02-aur-tools.sh
  ```

## Atajos esenciales en Hyprland

| Atajo | Acción |
| --- | --- |
| `Super + Q` | Abrir terminal (`kitty`) |
| `Super + Space` | Lanzador de aplicaciones (`rofi`) |
| `Super + C` | Cerrar ventana activa |
| `Super + M` | Salir de Hyprland |
| `Super + 1..0` | Cambiar de workspace (`+ Shift` mueve ventana) |
| `Super + V / F` | Alternar flotante / pantalla completa |
| `Super + L` | Bloquear pantalla (`hyprlock`) |
| `Print` | Captura de región al portapapeles (`grim` + `slurp` + `wl-copy`) |
| `3 dedos horizontal` | Cambiar workspace desde touchpad |
| Teclas multimedia | Volumen (`wpctl`), brillo (`brightnessctl`) y reproducción (`playerctl`) |

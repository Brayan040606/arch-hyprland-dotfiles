# Reglas de trabajo en Arch Linux (`RULES.md`)

Estas reglas aplican siempre que este repositorio se abra y edite en local dentro de la laptop con Arch Linux (tanto manualmente como mediante un agente de código).

## 1. Validación obligatoria de Hyprland

- **Configuración vigente:** desde Hyprland 0.57, Arch Linux utiliza únicamente `~/.config/hypr/hyprland.lua` (el formato legacy `hyprland.conf` fue eliminado).
- **Después de cualquier cambio** en `dotfiles/.config/hypr/` o en `~/.config/hypr/nvidia.lua`:
  1. Recarga la configuración con `hyprctl reload`.
  2. Ejecuta **`hyprctl configerrors`** y verifica que la salida esté vacía antes de dar el cambio por bueno o hacer commit.
- No introducir directivas deprecadas (`hyprland.conf`, `gestures:workspace_swipe`, `windowrulev2`, etc.); usar exclusivamente la API Lua vigente (`hl.config`, `hl.bind`, `hl.gesture`, `hl.window_rule`, `hl.monitor`, `hl.env`).

## 2. Gestión de configuración con GNU Stow

- **Todos los archivos versionados de usuario deben vivir bajo `dotfiles/`** respetando la ruta relativa a `$HOME` (por ejemplo, `dotfiles/.config/hypr/hyprland.lua`).
- **Despliegue único mediante GNU Stow** desde la raíz del repositorio:
  ```bash
  stow --no-folding -R -v -t "$HOME" dotfiles
  ```
- **No** editar archivos sueltos en `~/.config/` fuera de los enlaces simbólicos de Stow (excepto los archivos locales por equipo ignorados en `.gitignore`, como `~/.config/hypr/nvidia.lua`).
- Si un archivo ya existía en `~/.config/` antes de ejecutar `stow`, haz copia de seguridad explícita antes de reemplazarlo; nunca usar `--adopt` a ciegas sin revisar `git diff`.

## 3. Cambios críticos de sistema (confirmación explícita obligatoria)

**Pedir confirmación explícita del usuario antes de modificar o regenerar cualquiera de los siguientes elementos:**

- **GRUB y parámetros del kernel:** `/etc/default/grub`, `/boot/grub/grub.cfg`, `grub-mkconfig`.
- **Initramfs:** `/etc/mkinitcpio.conf`, `mkinitcpio -P`.
- **Particiones, sistemas de archivos y snapshots:** `fdisk`, `gdisk`, `parted`, `mkfs.*`, `/etc/fstab`, `btrfs` subvolumes o creación/borrado destructivo de configuraciones de `snapper`.

Antes de aplicar cualquier cambio de esta categoría, mostrar el comando exacto o diff propuesto y explicar el impacto y plan de reversión.

## 4. Portabilidad y hardware

- **No hardcodear hardware específico** (modelos de GPU, salidas de monitor fijas, PCI IDs o microcódigo fijo) en archivos versionados.
- Toda detección de hardware debe permanecer dinámica en tiempo de ejecución dentro de `scripts/`.
- Cualquier ajuste específico del equipo (como `~/.config/hypr/nvidia.lua`) debe mantenerse fuera de git (cubierto por `.gitignore`).

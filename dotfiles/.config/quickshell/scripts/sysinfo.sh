#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/sysinfo.sh
# Recolecta discos reales, resumen de sesión (uptime, kernel, paquetes) y top 5
# procesos por CPU y por RAM en una sola línea JSON. Portable en Arch Linux.
# -----------------------------------------------------------------------------
set -euo pipefail

python3 - <<'PY'
import json
import os
import subprocess
import time
from pathlib import Path


def run(cmd, timeout=2.0):
    try:
        return subprocess.check_output(
            cmd, stderr=subprocess.DEVNULL, text=True, timeout=timeout
        ).strip()
    except Exception:
        return ""


def human_gb(nbytes: int) -> str:
    gb = nbytes / (1024 ** 3)
    if gb >= 100:
        return f"{gb:.0f}G"
    if gb >= 10:
        return f"{gb:.1f}G"
    return f"{gb:.2f}G"


# --- Discos reales (evita tmpfs/devtmpfs/overlay y duplicados btrfs) ---
disks = []
seen_mounts = set()
seen_devs = set()
df_out = run(["df", "-P", "-B1", "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs", "-x", "overlay", "-x", "efivarfs", "-x", "vfat"])
for line in df_out.splitlines()[1:]:
    parts = line.split()
    if len(parts) < 6:
        continue
    dev, total_s, used_s, _avail_s, _pct_s, mount = parts[0], parts[1], parts[2], parts[3], parts[4], parts[5]
    if not dev.startswith("/dev/"):
        continue
    if mount in seen_mounts:
        continue
    # En Btrfs múltiples subvolúmenes comparten el mismo dispositivo y tamaño;
    # prioriza "/" y conserva otros puntos distintos (como /home si es disco aparte).
    if dev in seen_devs and mount != "/":
        continue
    if mount.startswith(("/boot", "/efi", "/.snapshots", "/var/cache", "/var/log")):
        continue
    try:
        total = int(total_s)
        used = int(used_s)
    except ValueError:
        continue
    if total <= 0:
        continue
    pct = max(0, min(100, round(100.0 * used / total)))
    seen_mounts.add(mount)
    seen_devs.add(dev)
    disks.append({
        "mount": mount,
        "used": human_gb(used),
        "total": human_gb(total),
        "pct": pct,
    })

# Prioriza "/" al principio y limita a 3 discos para no saturar la tarjeta
disks.sort(key=lambda d: (0 if d["mount"] == "/" else 1, d["mount"]))
disks = disks[:3]

# --- Uptime ---
uptime_str = "--"
try:
    secs = int(float(Path("/proc/uptime").read_text().split()[0]))
    days, rem = divmod(secs, 86400)
    hours, rem = divmod(rem, 3600)
    mins = rem // 60
    if days > 0:
        uptime_str = f"{days}d {hours}h {mins}m"
    elif hours > 0:
        uptime_str = f"{hours}h {mins}m"
    else:
        uptime_str = f"{mins}m"
except Exception:
    pass

# --- Kernel ---
kernel = run(["uname", "-r"]) or "--"

# --- Paquetes instalados (cacheado 60s para evitar spam a pacman) ---
pkg_count = "--"
cache_file = Path("/tmp/qs-pkgcount.json")
now = time.time()
cached_ok = False
if cache_file.is_file():
    try:
        c = json.loads(cache_file.read_text())
        if now - c.get("ts", 0) < 60:
            pkg_count = str(c["count"])
            cached_ok = True
    except Exception:
        pass
if not cached_ok:
    out = run(["pacman", "-Qq"], timeout=3.0)
    if out:
        cnt = len(out.splitlines())
        pkg_count = str(cnt)
        try:
            cache_file.write_text(json.dumps({"ts": now, "count": cnt}))
        except Exception:
            pass


SELF_PID = os.getpid()
PARENT_PID = os.getppid()


def top_procs(sort_key: str):
    out = run(["ps", "-eo", "pid,ppid,pcpu,pmem,comm", "--no-headers", f"--sort=-{sort_key}"])
    rows = []
    for line in out.splitlines():
        parts = line.split(None, 4)
        if len(parts) < 5:
            continue
        pid_s, ppid_s, cpu_s, mem_s, name = parts
        try:
            pid = int(pid_s)
            ppid = int(ppid_s)
            cpu_v = float(cpu_s)
            mem_v = float(mem_s)
        except ValueError:
            continue
        # Excluye sysinfo.sh, este proceso python3 y subprocesos propios (p. ej. ps)
        if pid in (SELF_PID, PARENT_PID) or ppid == SELF_PID:
            continue
        rows.append({
            "name": name.strip()[:22],
            "cpu": round(cpu_v, 1),
            "mem": round(mem_v, 1),
        })
        if len(rows) >= 5:
            break
    return rows


print(json.dumps({
    "disks": disks,
    "uptime": uptime_str,
    "kernel": kernel,
    "packages": pkg_count,
    "topCpu": top_procs("pcpu"),
    "topMem": top_procs("pmem"),
}, ensure_ascii=False))
PY

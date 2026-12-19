#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/metrics.sh
# Recolecta CPU, RAM, temperatura (detección dinámica de hwmon) y red en JSON.
# Portable entre equipos Intel/AMD sin hardcodear rutas de hardware.
# -----------------------------------------------------------------------------
set -euo pipefail

python3 - <<'PY'
import json
import os
import subprocess
import time
from pathlib import Path

runtime_dir = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
state_file = runtime_dir / "qs-metrics-state.json"

now = time.monotonic()
prev = {}
if state_file.is_file():
    try:
        prev = json.loads(state_file.read_text())
    except Exception:
        prev = {}

# --- CPU (/proc/stat) ---
cpu_pct = 0
cur_cpu = None
try:
    parts = Path("/proc/stat").read_text().splitlines()[0].split()[1:]
    nums = [int(x) for x in parts]
    idle = nums[3] + (nums[4] if len(nums) > 4 else 0)
    total = sum(nums)
    cur_cpu = [idle, total]
    if "cpu" in prev and len(prev["cpu"]) == 2:
        dt = total - prev["cpu"][1]
        di = idle - prev["cpu"][0]
        if dt > 0:
            cpu_pct = max(0, min(100, round(100.0 * (dt - di) / dt)))
except Exception:
    pass

# --- RAM (/proc/meminfo) ---
ram_total_kb = 0
ram_avail_kb = 0
try:
    for line in Path("/proc/meminfo").read_text().splitlines():
        if line.startswith("MemTotal:"):
            ram_total_kb = int(line.split()[1])
        elif line.startswith("MemAvailable:"):
            ram_avail_kb = int(line.split()[1])
except Exception:
    pass

ram_used_kb = max(0, ram_total_kb - ram_avail_kb)
ram_pct = round(100.0 * ram_used_kb / ram_total_kb) if ram_total_kb > 0 else 0
ram_used_gb = f"{ram_used_kb / (1024 * 1024):.1f}"
ram_total_gb = f"{ram_total_kb / (1024 * 1024):.1f}"

# --- Temperatura CPU (detección dinámica en /sys/class/hwmon/) ---
temp_c = None
priority_names = ("coretemp", "k10temp", "zenpower", "cpu_thermal", "acpitz")
found = {}
try:
    for hw in sorted(Path("/sys/class/hwmon").glob("hwmon*")):
        name_f = hw / "name"
        if not name_f.is_file():
            continue
        name = name_f.read_text().strip()
        if name not in priority_names:
            continue
        temps = []
        for tf in sorted(hw.glob("temp*_input")):
            try:
                val = int(tf.read_text().strip()) / 1000.0
                if 5.0 < val < 125.0:
                    temps.append(val)
            except Exception:
                continue
        if temps:
            found.setdefault(name, max(temps))
    for p in priority_names:
        if p in found:
            temp_c = round(found[p])
            break
except Exception:
    pass

# --- Red (interfaz activa dinámica) ---
net_state = "off"
net_name = "Sin red"
rx_kbps = 0
tx_kbps = 0
cur_net = None
try:
    active_iface = None
    for iface in sorted(Path("/sys/class/net").iterdir()):
        iname = iface.name
        if iname == "lo" or iname.startswith(("veth", "docker", "br-", "virbr")):
            continue
        state_f = iface / "operstate"
        if state_f.is_file() and state_f.read_text().strip() == "up":
            active_iface = iface
            break
    if active_iface is not None:
        iname = active_iface.name
        is_wifi = (active_iface / "wireless").exists()
        net_state = "wifi" if is_wifi else "eth"
        net_name = iname
        if is_wifi:
            try:
                out = subprocess.check_output(
                    ["nmcli", "-t", "-f", "GENERAL.CONNECTION", "dev", "show", iname],
                    stderr=subprocess.DEVNULL,
                    text=True,
                    timeout=0.6,
                )
                for line in out.splitlines():
                    if line.startswith("GENERAL.CONNECTION:"):
                        ssid = line.split(":", 1)[1].strip()
                        if ssid and ssid != "--":
                            net_name = ssid
                        break
            except Exception:
                pass
        rx_b = int((active_iface / "statistics" / "rx_bytes").read_text().strip())
        tx_b = int((active_iface / "statistics" / "tx_bytes").read_text().strip())
        cur_net = [iname, rx_b, tx_b, now]
        if "net" in prev and len(prev["net"]) == 4 and prev["net"][0] == iname:
            dt = now - prev["net"][3]
            if dt > 0.2:
                rx_kbps = max(0, round((rx_b - prev["net"][1]) / 1024.0 / dt))
                tx_kbps = max(0, round((tx_b - prev["net"][2]) / 1024.0 / dt))
except Exception:
    pass

try:
    new_state = {}
    if cur_cpu is not None:
        new_state["cpu"] = cur_cpu
    if cur_net is not None:
        new_state["net"] = cur_net
    state_file.write_text(json.dumps(new_state))
except Exception:
    pass

print(json.dumps({
    "cpu": cpu_pct,
    "ramPct": ram_pct,
    "ramUsed": ram_used_gb,
    "ramTotal": ram_total_gb,
    "temp": temp_c if temp_c is not None else -1,
    "netState": net_state,
    "netName": net_name,
    "rxKbps": rx_kbps,
    "txKbps": tx_kbps,
}))
PY

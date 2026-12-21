#!/usr/bin/env python3
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/ollama-hw.py
# Inspecciona hardware real (RAM con free -m, VRAM con nvidia-smi si existe) y
# estado local de Ollama (http://127.0.0.1:11434/api/tags).
# Devuelve una sola línea JSON con semáforo de viabilidad para modelos locales.
# -----------------------------------------------------------------------------
import json
import os
import shutil
import subprocess
import urllib.request

RECOMMENDED = [
    ("gemma3:1b", "0.8 GB", 1500),
    ("llama3.2:3b", "2.0 GB", 2800),
    ("qwen3:4b", "2.6 GB", 3400),
    ("gemma3:4b", "3.3 GB", 4000),
    ("deepseek-r1:7b", "4.7 GB", 5800),
    ("qwen3:8b", "5.2 GB", 6400),
]


def read_ram_mb() -> tuple[int, int]:
    try:
        env = {**os.environ, "LC_ALL": "C"}
        out = subprocess.check_output(
            ["free", "-m"], stderr=subprocess.DEVNULL, text=True, timeout=2.0, env=env
        )
        for line in out.splitlines():
            if line.startswith("Mem:"):
                parts = line.split()
                total = int(parts[1])
                avail = int(parts[6]) if len(parts) >= 7 else int(parts[3])
                return total, avail
    except Exception:
        pass
    return 0, 0


def read_gpu() -> tuple[bool, str, int, int]:
    if not shutil.which("nvidia-smi"):
        return False, "", 0, 0
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=name,memory.total,memory.free", "--format=csv,noheader,nounits"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=2.0,
        ).strip()
        if not out:
            return False, "", 0, 0
        line = out.splitlines()[0]
        parts = [p.strip() for p in line.split(",")]
        if len(parts) >= 3:
            name = parts[0]
            total = int(float(parts[1]))
            free = int(float(parts[2]))
            return True, name, total, free
    except Exception:
        pass
    return False, "", 0, 0


def read_ollama() -> tuple[bool, bool, list[str]]:
    installed_bin = shutil.which("ollama") is not None
    try:
        with urllib.request.urlopen("http://127.0.0.1:11434/api/tags", timeout=1.5) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="replace"))
        models = []
        for entry in data.get("models") or []:
            if isinstance(entry, dict) and entry.get("name"):
                models.append(str(entry["name"]))
        return installed_bin, True, models
    except Exception:
        return installed_bin, False, []


def is_model_installed(target: str, installed_list: list[str]) -> bool:
    for m in installed_list:
        if m == target or m == f"{target}:latest":
            return True
    return False


def evaluate(req_mb: int, ram_total: int, has_gpu: bool, vram_total: int) -> tuple[str, str]:
    if has_gpu and vram_total >= req_mb + 700:
        return "green", "Fluido en GPU"
    if not has_gpu and ram_total >= req_mb + 3500:
        return "green", "Fluido en RAM"
    if has_gpu and vram_total >= req_mb:
        return "orange", "Ajustado en GPU"
    if ram_total >= req_mb + 2200:
        return "orange", "Híbrido GPU/RAM" if has_gpu else "Justo en RAM"
    return "red", "Poca memoria"


def main() -> None:
    ram_total, ram_avail = read_ram_mb()
    has_gpu, gpu_name, vram_total, vram_free = read_gpu()
    ollama_bin, ollama_running, installed_models = read_ollama()

    rec_rows = []
    for name, size_lbl, req_mb in RECOMMENDED:
        status, note = evaluate(req_mb, ram_total, has_gpu, vram_total)
        rec_rows.append({
            "name": name,
            "size": size_lbl,
            "reqMb": req_mb,
            "reqGb": f"{req_mb / 1024:.1f} GB",
            "status": status,
            "note": note,
            "installed": is_model_installed(name, installed_models),
        })

    print(json.dumps({
        "ollamaInstalled": ollama_bin,
        "ollamaRunning": ollama_running,
        "ramTotalMb": ram_total,
        "ramAvailMb": ram_avail,
        "hasGpu": has_gpu,
        "gpuName": gpu_name,
        "vramTotalMb": vram_total,
        "vramFreeMb": vram_free,
        "installed": installed_models,
        "recommended": rec_rows,
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

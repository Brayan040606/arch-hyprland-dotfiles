#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/weather.sh
# Consulta wttr.in por IP automática (en español cuando existe), acorta el
# nombre de la ciudad para evitar desbordamientos, guarda cache local y emite
# JSON limpio.
# -----------------------------------------------------------------------------
set -euo pipefail

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}"
CACHE_FILE="${CACHE_DIR}/qs-weather.json"
mkdir -p "${CACHE_DIR}"

if curl -sf --max-time 6 'https://wttr.in/?format=j1&lang=es' -o "${CACHE_FILE}.tmp" 2>/dev/null && [[ -s "${CACHE_FILE}.tmp" ]]; then
    mv "${CACHE_FILE}.tmp" "${CACHE_FILE}"
else
    rm -f "${CACHE_FILE}.tmp"
fi

if [[ ! -s "${CACHE_FILE}" ]]; then
    printf '{"ok":false,"temp":"--","city":"Sin red","desc":"No disponible","feels":"--","humidity":"--","icon":"󰖐"}\n'
    exit 0
fi

python3 - "${CACHE_FILE}" <<'PY'
import json
import re
import sys
from pathlib import Path

ICONS = {
    "113": "󰖙",
    "116": "󰖕",
    "119": "󰖐",
    "122": "󰖐",
    "143": "󰖑",
    "176": "󰖗",
    "179": "󰖘",
    "182": "󰖘",
    "185": "󰖗",
    "200": "󰖓",
    "227": "󰖘",
    "230": "󰖘",
    "248": "󰖑",
    "260": "󰖑",
    "263": "󰖗",
    "266": "󰖗",
    "281": "󰖗",
    "284": "󰖗",
    "293": "󰖗",
    "296": "󰖗",
    "299": "󰖖",
    "302": "󰖖",
    "305": "󰖖",
    "308": "󰖖",
    "311": "󰖗",
    "314": "󰖖",
    "323": "󰖘",
    "326": "󰖘",
    "332": "󰖘",
    "338": "󰖘",
    "353": "󰖗",
    "356": "󰖖",
    "359": "󰖖",
    "386": "󰖓",
    "389": "󰖓",
}

DESC_ES = {
    "sunny": "Soleado",
    "clear": "Despejado",
    "partly cloudy": "Parc. nublado",
    "cloudy": "Nublado",
    "overcast": "Cubierto",
    "mist": "Neblina",
    "fog": "Niebla",
    "patchy rain possible": "Lluvia aislada",
    "patchy rain nearby": "Lluvia cercana",
    "light rain": "Lluvia ligera",
    "moderate rain": "Lluvia moderada",
    "heavy rain": "Lluvia intensa",
    "light drizzle": "Llovizna ligera",
    "thundery outbreaks possible": "Posible tormenta",
}


def short_city(raw_city: str, region: str) -> str:
    # Elimina paréntesis largos (ej. "El Treinta Y Nueve (Dos Jagueeyes)")
    city = re.sub(r"\s*\([^)]*\)", "", raw_city).strip()
    city = re.sub(r"\s+", " ", city)
    if len(city) > 18 and region:
        reg = re.sub(r"\s*\([^)]*\)", "", region).strip()
        if 0 < len(reg) <= 18:
            city = reg
    if len(city) > 18:
        words = city.split()
        if len(words) > 2:
            city = " ".join(words[:2])
        if len(city) > 18:
            city = city[:17].rstrip() + "…"
    return city or "Ubicación"


def short_desc(cc: dict) -> str:
    es_list = cc.get("lang_es") or []
    en_list = cc.get("weatherDesc") or []
    if es_list and es_list[0].get("value", "").strip():
        d = es_list[0]["value"].strip()
    elif en_list and en_list[0].get("value", "").strip():
        raw = en_list[0]["value"].strip()
        d = DESC_ES.get(raw.lower(), raw)
    else:
        d = "Despejado"
    if len(d) > 22:
        d = d[:21].rstrip() + "…"
    return d


try:
    raw = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    cc = raw["current_condition"][0]
    area = (raw.get("nearest_area") or [{}])[0]
    raw_city = ((area.get("areaName") or [{}])[0]).get("value", "Ubicación")
    region = ((area.get("region") or [{}])[0]).get("value", "")
    code = str(cc.get("weatherCode", "119"))
    print(json.dumps({
        "ok": True,
        "temp": str(cc.get("temp_C", "--")),
        "city": short_city(raw_city, region),
        "desc": short_desc(cc),
        "feels": str(cc.get("FeelsLikeC", "--")),
        "humidity": str(cc.get("humidity", "--")),
        "icon": ICONS.get(code, "󰖐"),
    }, ensure_ascii=False))
except Exception:
    print(json.dumps({
        "ok": False,
        "temp": "--",
        "city": "Clima",
        "desc": "No disponible",
        "feels": "--",
        "humidity": "--",
        "icon": "󰖐",
    }, ensure_ascii=False))
PY

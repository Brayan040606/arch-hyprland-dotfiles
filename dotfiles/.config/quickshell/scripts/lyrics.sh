#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/lyrics.sh
# Obtiene letras sincronizadas (o planas) desde lrclib.net limpiando metadatos
# típicos de YouTube Music (" - Topic", "VEVO", "(Official Video)", "[HD]", etc.)
# y cachea el resultado por canción en /tmp/qs-lyrics/.
#
# Uso:
#   lyrics.sh                       # lee pista actual desde playerctl
#   lyrics.sh "Artista" "Título" [duracion_seg]
# -----------------------------------------------------------------------------
set -euo pipefail

python3 - "$@" <<'PY'
import hashlib
import json
import re
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

CACHE_DIR = Path("/tmp/qs-lyrics")
CACHE_DIR.mkdir(parents=True, exist_ok=True)
UA = "arch-hyprland-quickshell/1.0 (https://github.com/Brayan040606/arch-hyprland-dotfiles)"

TAG_WORDS = (
    r"official\s*(?:music\s*)?(?:video|audio|lyric(?:s)?(?:\s*video)?|visualizer|mv|m/v)|"
    r"lyric(?:s)?(?:\s*video)?|audio\s*only|music\s*video|visualizer|full\s*audio|"
    r"hd|hq|4k|uhd|1080p|720p|explicit|clean|radio\s*edit|single\s*version|"
    r"remaster(?:ed)?(?:\s*\d{4})?|live(?:\s+at\s+[^)\]]+)?|en\s+vivo|"
    r"video\s+oficial|audio\s+oficial|letra(?:s)?|con\s+letra|sub\.?\s*español|"
    r"feat\.?[^)\]]*|ft\.?[^)\]]*|prod\.?[^)\]]*|with\s+[^)\]]+"
)
BRACKET_TAG_RE = re.compile(rf"\s*[\(\[]\s*(?:{TAG_WORDS})\s*[\)\]]", re.IGNORECASE)
GENERIC_SUFFIX_RE = re.compile(
    r"\s*(?:\||—|–|-)\s*(?:official\s*(?:music\s*)?(?:video|audio|lyric(?:s)?|visualizer)|"
    r"video\s+oficial|audio\s+oficial|lyric(?:s)?(?:\s*video)?|hd|4k).*$",
    re.IGNORECASE,
)
FEAT_TAIL_RE = re.compile(r"\s+(?:feat\.?|ft\.?)\s+.*$", re.IGNORECASE)
TOPIC_RE = re.compile(r"\s*-\s*topic\s*$", re.IGNORECASE)
VEVO_RE = re.compile(r"\s*vevo\s*$", re.IGNORECASE)
LRC_TIME_RE = re.compile(r"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]")


def clean_artist(raw: str) -> str:
    s = raw.strip()
    s = TOPIC_RE.sub("", s)
    s = VEVO_RE.sub("", s)
    s = re.sub(r"\s*official\s*$", "", s, flags=re.IGNORECASE)
    s = re.sub(r"\s+", " ", s).strip(" -|")
    return s


def clean_title(raw: str) -> str:
    s = raw.strip()
    # Aplica múltiples pasadas para etiquetas anidadas o consecutivas
    for _ in range(3):
        s_new = BRACKET_TAG_RE.sub("", s)
        if s_new == s:
            break
        s = s_new
    s = GENERIC_SUFFIX_RE.sub("", s)
    s = FEAT_TAIL_RE.sub("", s)
    # Si todavía quedan sufijos entre paréntesis vacíos o ruido al final
    s = re.sub(r"\s*[\(\[]\s*[\)\]]", "", s)
    s = re.sub(r"\s+", " ", s).strip(" -|")
    return s


def fetch_json(url: str):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:
            if resp.status == 200:
                return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None
    return None


def parse_lrc(text: str):
    out = []
    for raw_line in text.splitlines():
        matches = list(LRC_TIME_RE.finditer(raw_line))
        if not matches:
            continue
        lyric = LRC_TIME_RE.sub("", raw_line).strip()
        if not lyric:
            continue
        for m in matches:
            mins = int(m.group(1))
            secs = int(m.group(2))
            frac = m.group(3) or "0"
            ms = float("0." + frac)
            out.append({"t": round(mins * 60 + secs + ms, 2), "text": lyric})
    out.sort(key=lambda item: item["t"])
    return out


def to_payload(item: dict, fallback_artist: str, fallback_title: str):
    synced_raw = (item.get("syncedLyrics") or "").strip()
    plain_raw = (item.get("plainLyrics") or "").strip()
    if synced_raw:
        lines = parse_lrc(synced_raw)
        if lines:
            return {
                "ok": True,
                "synced": True,
                "title": item.get("trackName") or fallback_title,
                "artist": item.get("artistName") or fallback_artist,
                "lines": lines,
            }
    if plain_raw:
        lines = [{"t": 0.0, "text": ln.strip()} for ln in plain_raw.splitlines() if ln.strip()]
        if lines:
            return {
                "ok": True,
                "synced": False,
                "title": item.get("trackName") or fallback_title,
                "artist": item.get("artistName") or fallback_artist,
                "lines": lines,
            }
    return None


# --- Obtener metadatos desde args o playerctl ---
raw_artist = ""
raw_title = ""
duration_sec = 0

if len(sys.argv) >= 3:
    raw_artist = sys.argv[1]
    raw_title = sys.argv[2]
    if len(sys.argv) >= 4:
        try:
            duration_sec = int(round(float(sys.argv[3])))
        except Exception:
            duration_sec = 0
else:
    try:
        meta = subprocess.check_output(
            ["playerctl", "metadata", "--format", "{{artist}}|||{{title}}|||{{mpris:length}}"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=2.0,
        ).strip()
    except Exception:
        meta = ""
    if meta:
        parts = meta.split("|||")
        raw_artist = parts[0] if len(parts) > 0 else ""
        raw_title = parts[1] if len(parts) > 1 else ""
        if len(parts) > 2 and parts[2].isdigit():
            duration_sec = round(int(parts[2]) / 1_000_000.0)

artist = clean_artist(raw_artist)
title = clean_title(raw_title)

# Si el título trae "Artista - Canción", úsalo como pista extra si artist está vacío
if not artist and " - " in title:
    maybe_a, maybe_t = title.split(" - ", 1)
    artist = clean_artist(maybe_a)
    title = clean_title(maybe_t)

if not title:
    print(json.dumps({"ok": False, "synced": False, "error": "Sin canción activa", "lines": []}, ensure_ascii=False))
    sys.exit(0)

# --- Cache en /tmp/qs-lyrics/ ---
cache_key = f"{artist.lower()}|{title.lower()}|{duration_sec}"
cache_file = CACHE_DIR / (hashlib.sha1(cache_key.encode("utf-8")).hexdigest() + ".json")
if cache_file.is_file():
    print(cache_file.read_text(encoding="utf-8"))
    sys.exit(0)

result = None

# 1) Intento exacto: /api/get con artist_name, track_name y duration
if artist:
    params = {"artist_name": artist, "track_name": title}
    if duration_sec > 0:
        params["duration"] = str(duration_sec)
    item = fetch_json("https://lrclib.net/api/get?" + urllib.parse.urlencode(params))
    if isinstance(item, dict) and not item.get("statusCode"):
        result = to_payload(item, artist, title)

# 2) Fallback: /api/search?q=<artista> <titulo>
if result is None:
    query = f"{artist} {title}".strip()
    items = fetch_json("https://lrclib.net/api/search?" + urllib.parse.urlencode({"q": query}))
    if isinstance(items, list):
        plain_candidate = None
        for it in items:
            if not isinstance(it, dict):
                continue
            cand = to_payload(it, artist, title)
            if cand is None:
                continue
            if cand["synced"]:
                result = cand
                break
            if plain_candidate is None:
                plain_candidate = cand
        if result is None:
            result = plain_candidate

if result is None:
    result = {"ok": False, "synced": False, "title": title, "artist": artist, "error": "Sin letras disponibles", "lines": []}

out_str = json.dumps(result, ensure_ascii=False)
# Cachea aciertos siempre; no cachea fallos si no hubo red (ttl implícito solo /tmp)
if result["ok"]:
    cache_file.write_text(out_str, encoding="utf-8")
print(out_str)
PY

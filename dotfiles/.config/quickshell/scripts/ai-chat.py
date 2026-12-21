#!/usr/bin/env python3
# -----------------------------------------------------------------------------
# dotfiles/.config/quickshell/scripts/ai-chat.py
# Backend HTTP ligero (solo stdlib urllib.request) para AIChat.qml.
# - Acepta archivo temporal JSON opcional como argumento (se borra al terminar)
#   o una línea JSON por stdin (compatibilidad CLI).
# - timeout=30 en urlopen + signal.alarm(30) como límite total real.
# - Nunca expone ni imprime claves de ~/.local/share/quickshell/ai_config.json.
# - Devuelve siempre JSON válido: {"ok": true, "reply": "..."} o {"ok": false, "error": "..."}.
# -----------------------------------------------------------------------------
import json
import os
import signal
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

MAX_HISTORY_MSGS = 16
MAX_REPLY_CHARS = 16000
REQUEST_TIMEOUT_SEC = 30


class HardTimeoutError(TimeoutError):
    pass


def _handle_alarm(_signum, _frame) -> None:
    raise HardTimeoutError(f"Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s)")


def data_dir() -> Path:
    xdg = os.environ.get("XDG_DATA_HOME", "").strip()
    base = Path(xdg) if xdg else (Path.home() / ".local" / "share")
    return base / "quickshell"


def config_path() -> Path:
    return data_dir() / "ai_config.json"


def load_config() -> dict:
    cfg_path = config_path()
    if not cfg_path.is_file():
        return {}
    try:
        data = json.loads(cfg_path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_config_secure(payload: dict) -> None:
    d = data_dir()
    d.mkdir(parents=True, exist_ok=True)
    cfg_path = config_path()
    tmp_path = d / ".ai_config.json.tmp"
    clean = {
        "geminiKey": str(payload.get("geminiKey", "")).strip(),
        "openrouterKey": str(payload.get("openrouterKey", "")).strip(),
        "selectedProvider": str(payload.get("selectedProvider", "gemini")).strip(),
        "selectedModel": str(payload.get("selectedModel", "gemini-4-hydrogen")).strip(),
    }
    raw = (json.dumps(clean, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    fd = os.open(str(tmp_path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, raw)
    finally:
        os.close(fd)
    os.chmod(str(tmp_path), 0o600)
    os.replace(str(tmp_path), str(cfg_path))
    os.chmod(str(cfg_path), 0o600)


def sanitize_error(msg: str, secret_values: tuple[str, ...] = ()) -> str:
    clean = str(msg or "Error desconocido").strip()
    for s in secret_values:
        if s and len(s) >= 6:
            clean = clean.replace(s, "[REDACTED]")
    return clean[:500]


def post_json(url: str, payload: dict, headers: dict, timeout: int = REQUEST_TIMEOUT_SEC) -> dict:
    body = json.dumps(payload).encode("utf-8")
    req_headers = {"Content-Type": "application/json", **headers}
    req = urllib.request.Request(url, data=body, headers=req_headers, method="POST")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        # Límite de lectura para evitar respuestas anormalmente grandes
        raw_bytes = resp.read(2 * 1024 * 1024)
        raw = raw_bytes.decode("utf-8", errors="replace")
        return json.loads(raw)


def parse_http_error(exc: urllib.error.HTTPError, secrets: tuple[str, ...] = ()) -> str:
    try:
        raw = exc.read(16384).decode("utf-8", errors="replace")
        data = json.loads(raw)
        if isinstance(data, dict):
            err = data.get("error")
            if isinstance(err, dict):
                msg = err.get("message") or err.get("status")
                if msg:
                    return sanitize_error(f"HTTP {exc.code}: {msg}", secrets)
            elif isinstance(err, str) and err:
                return sanitize_error(f"HTTP {exc.code}: {err}", secrets)
    except Exception:
        pass
    finally:
        try:
            exc.close()
        except Exception:
            pass
    return sanitize_error(f"HTTP {exc.code}: {exc.reason}", secrets)


def normalize_history(history) -> list[dict]:
    msgs = []
    if not isinstance(history, list):
        return msgs
    for item in history:
        if not isinstance(item, dict):
            continue
        role = item.get("role", "")
        content = str(item.get("content", "")).strip()
        if role not in ("user", "assistant") or not content:
            continue
        msgs.append({"role": role, "content": content[:MAX_REPLY_CHARS]})
    return msgs[-MAX_HISTORY_MSGS:]


def clip_reply(text: str) -> str:
    t = text.strip()
    if len(t) > MAX_REPLY_CHARS:
        return t[:MAX_REPLY_CHARS] + "\n… [respuesta truncada]"
    return t


def call_gemini(model: str, history: list[dict], api_key: str) -> str:
    if not api_key:
        raise ValueError("Falta la API key de Google AI Studio. Configúrala en Ajustes.")
    safe_model = urllib.parse.quote(model, safe="-_.")
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{safe_model}:generateContent"
    contents = [
        {
            "role": "user" if m["role"] == "user" else "model",
            "parts": [{"text": m["content"]}],
        }
        for m in history
    ]
    data = post_json(
        url,
        {"contents": contents},
        {"x-goog-api-key": api_key},
        timeout=REQUEST_TIMEOUT_SEC,
    )
    if not isinstance(data, dict):
        raise ValueError("Gemini devolvió un objeto inesperado.")
    candidates = data.get("candidates") or []
    if not isinstance(candidates, list) or not candidates:
        feedback = data.get("promptFeedback") or {}
        reason = feedback.get("blockReason") if isinstance(feedback, dict) else None
        if reason:
            raise ValueError(f"Respuesta bloqueada por Gemini ({reason}).")
        raise ValueError("Gemini no devolvió candidatos de respuesta.")

    first = candidates[0] if isinstance(candidates[0], dict) else {}
    content = first.get("content") if isinstance(first.get("content"), dict) else {}
    parts = content.get("parts") or []
    if not isinstance(parts, list):
        parts = []

    texts = []
    for p in parts:
        if not isinstance(p, dict):
            continue
        if p.get("thought") is True:
            continue
        t = p.get("text")
        if isinstance(t, str) and t.strip():
            texts.append(t)

    reply = clip_reply("\n".join(texts))
    if not reply:
        finish = first.get("finishReason")
        if finish and finish != "STOP":
            raise ValueError(f"Gemini no devolvió texto (finishReason: {finish}).")
        if any(isinstance(p, dict) and p.get("thought") is True for p in parts):
            raise ValueError("Gemini solo devolvió partes de razonamiento (thought) sin respuesta final.")
        raise ValueError("Gemini devolvió una respuesta vacía.")
    return reply


def call_openrouter(model: str, history: list[dict], api_key: str) -> str:
    if not api_key:
        raise ValueError("Falta la API key de OpenRouter. Configúrala en Ajustes.")
    url = "https://openrouter.ai/api/v1/chat/completions"
    data = post_json(
        url,
        {"model": model, "messages": history},
        {
            "Authorization": f"Bearer {api_key}",
            "HTTP-Referer": "https://github.com/Brayan040606/arch-hyprland-dotfiles",
            "X-Title": "Quickshell AI Chat",
        },
        timeout=REQUEST_TIMEOUT_SEC,
    )
    choices = data.get("choices") or []
    if not isinstance(choices, list) or not choices:
        raise ValueError("OpenRouter no devolvió ninguna respuesta.")
    msg = (choices[0].get("message") or {}) if isinstance(choices[0], dict) else {}
    content = msg.get("content")
    if isinstance(content, list):
        parts = [c.get("text", "") for c in content if isinstance(c, dict) and isinstance(c.get("text"), str)]
        reply = clip_reply("\n".join(parts))
    else:
        reply = clip_reply(str(content or ""))
    if not reply:
        raise ValueError("El modelo devolvió una respuesta vacía.")
    return reply


def call_ollama(model: str, history: list[dict]) -> str:
    url = "http://127.0.0.1:11434/api/chat"
    data = post_json(
        url,
        {"model": model, "messages": history, "stream": False},
        {},
        timeout=REQUEST_TIMEOUT_SEC,
    )
    err = data.get("error") if isinstance(data, dict) else None
    if err:
        raise ValueError(f"Ollama: {err}")
    msg = (data.get("message") or {}) if isinstance(data, dict) else {}
    reply = clip_reply(str(msg.get("content") or ""))
    if not reply:
        raise ValueError("Ollama devolvió una respuesta vacía.")
    return reply


def emit(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def read_payload(file_arg: str | None) -> str:
    if file_arg:
        p = Path(file_arg)
        return p.read_text(encoding="utf-8")
    return sys.stdin.readline()


def cleanup_temp(file_arg: str | None) -> None:
    if not file_arg:
        return
    try:
        Path(file_arg).unlink(missing_ok=True)
    except Exception:
        pass


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] == "--load-config":
        cfg = load_config()
        emit({
            "ok": True,
            "geminiKey": str(cfg.get("geminiKey", "")),
            "openrouterKey": str(cfg.get("openrouterKey", "")),
            "selectedProvider": str(cfg.get("selectedProvider", "gemini")),
            "selectedModel": str(cfg.get("selectedModel", "gemini-4-hydrogen")),
        })
        return

    if args and args[0] == "--save-config":
        cfg_file_arg = args[1] if len(args) > 1 else None
        try:
            raw_cfg = read_payload(cfg_file_arg)
            payload = json.loads(raw_cfg) if raw_cfg.strip() else {}
            if not isinstance(payload, dict):
                raise ValueError("Formato inválido.")
            save_config_secure(payload)
            emit({"ok": True})
        except Exception as exc:
            emit({"ok": False, "error": sanitize_error(str(exc))})
        finally:
            cleanup_temp(cfg_file_arg)
        return

    req_file_arg = args[0] if args else None
    secrets: tuple[str, ...] = ()
    provider = ""

    # Límite total real (cubre DNS lento, TLS y streaming colgado)
    if hasattr(signal, "SIGALRM"):
        signal.signal(signal.SIGALRM, _handle_alarm)
        signal.alarm(REQUEST_TIMEOUT_SEC)

    try:
        raw = read_payload(req_file_arg)
        if not raw.strip():
            emit({"ok": False, "error": "Entrada JSON vacía."})
            return

        req = json.loads(raw)
        if not isinstance(req, dict):
            emit({"ok": False, "error": "Entrada JSON inválida."})
            return

        provider = str(req.get("provider", "")).strip().lower()
        model = str(req.get("model", "")).strip()
        history = normalize_history(req.get("history", []))
        if not model:
            emit({"ok": False, "error": "No se especificó ningún modelo."})
            return
        if not history:
            emit({"ok": False, "error": "El historial está vacío."})
            return

        cfg = load_config()
        if provider == "gemini":
            key = str(req.get("apiKey") or cfg.get("geminiKey") or "").strip()
            secrets = (key,)
            reply = call_gemini(model, history, key)
        elif provider == "openrouter":
            key = str(req.get("apiKey") or cfg.get("openrouterKey") or "").strip()
            secrets = (key,)
            reply = call_openrouter(model, history, key)
        elif provider == "ollama":
            reply = call_ollama(model, history)
        else:
            emit({"ok": False, "error": f"Proveedor no soportado: {provider}"})
            return
        emit({"ok": True, "reply": reply})
    except HardTimeoutError:
        emit({"ok": False, "error": f"Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s) al contactar al modelo."})
    except urllib.error.HTTPError as exc:
        emit({"ok": False, "error": parse_http_error(exc, secrets)})
    except urllib.error.URLError as exc:
        if isinstance(exc.reason, TimeoutError):
            emit({"ok": False, "error": f"Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s) al contactar al modelo."})
        elif provider == "ollama":
            emit({"ok": False, "error": "Ollama no responde en 127.0.0.1:11434. Inicia el servicio primero."})
        else:
            emit({"ok": False, "error": sanitize_error(f"Error de conexión: {exc.reason}", secrets)})
    except TimeoutError:
        emit({"ok": False, "error": f"Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s) al contactar al modelo."})
    except json.JSONDecodeError as exc:
        emit({"ok": False, "error": sanitize_error(f"Respuesta JSON inválida: {exc}", secrets)})
    except Exception as exc:
        emit({"ok": False, "error": sanitize_error(str(exc), secrets)})
    finally:
        if hasattr(signal, "SIGALRM"):
            signal.alarm(0)
        cleanup_temp(req_file_arg)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        emit({"ok": False, "error": f"Error interno en ai-chat.py: {exc}"})

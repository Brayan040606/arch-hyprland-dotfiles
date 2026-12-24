use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{self, BufRead, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{sync_channel, RecvTimeoutError};
use std::thread;
use std::time::Duration;

const MAX_HISTORY_MSGS: usize = 16;
const MAX_REPLY_CHARS: usize = 16000;
const REQUEST_TIMEOUT_SEC: u64 = 30;
const MAX_RESP_BYTES: u64 = 2 * 1024 * 1024;
const MAX_ERR_BYTES: u64 = 16 * 1024;

#[derive(Deserialize, Default)]
struct StoredConfig {
    #[serde(rename = "geminiKey", default)]
    gemini_key: String,
    #[serde(rename = "openrouterKey", default)]
    openrouter_key: String,
    #[serde(rename = "selectedProvider", default = "default_provider")]
    selected_provider: String,
    #[serde(rename = "selectedModel", default = "default_model")]
    selected_model: String,
}

fn default_provider() -> String {
    "gemini".to_string()
}

fn default_model() -> String {
    "gemini-4-hydrogen".to_string()
}

#[derive(Serialize)]
struct HistoryMsg {
    role: String,
    content: String,
}

fn data_dir() -> PathBuf {
    let base = env::var("XDG_DATA_HOME").ok().filter(|s| !s.is_empty());
    match base {
        Some(xdg) => PathBuf::from(xdg).join("quickshell"),
        None => {
            let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
            PathBuf::from(home).join(".local/share/quickshell")
        }
    }
}

fn config_path() -> PathBuf {
    data_dir().join("ai_config.json")
}

fn load_config() -> StoredConfig {
    let p = config_path();
    fs::read_to_string(p)
        .ok()
        .and_then(|raw| serde_json::from_str(&raw).ok())
        .unwrap_or_else(|| StoredConfig {
            selected_provider: default_provider(),
            selected_model: default_model(),
            ..Default::default()
        })
}

fn save_config_secure(payload: &Value) -> Result<(), String> {
    let dir = data_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("No se pudo crear directorio: {e}"))?;
    let cfg_path = config_path();
    let tmp_path = dir.join(".ai_config.json.tmp");

    let clean = json!({
        "geminiKey": payload.get("geminiKey").and_then(Value::as_str).unwrap_or("").trim(),
        "openrouterKey": payload.get("openrouterKey").and_then(Value::as_str).unwrap_or("").trim(),
        "selectedProvider": payload.get("selectedProvider").and_then(Value::as_str).unwrap_or("gemini").trim(),
        "selectedModel": payload.get("selectedModel").and_then(Value::as_str).unwrap_or("gemini-4-hydrogen").trim(),
    });
    let mut raw = serde_json::to_string_pretty(&clean).map_err(|e| e.to_string())?;
    raw.push('\n');

    let mut f = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp_path)
        .map_err(|e| format!("No se pudo escribir configuración: {e}"))?;
    f.write_all(raw.as_bytes()).map_err(|e| e.to_string())?;
    drop(f);

    let perm = fs::Permissions::from_mode(0o600);
    let _ = fs::set_permissions(&tmp_path, perm.clone());
    fs::rename(&tmp_path, &cfg_path).map_err(|e| e.to_string())?;
    let _ = fs::set_permissions(&cfg_path, perm);
    Ok(())
}

fn emit(v: Value) {
    let out = serde_json::to_string(&v).unwrap_or_else(|_| {
        "{\"ok\":false,\"error\":\"Error al serializar respuesta\"}".to_string()
    });
    let mut stdout = io::stdout().lock();
    let _ = writeln!(stdout, "{out}");
    let _ = stdout.flush();
}

fn sanitize_error(msg: &str, secrets: &[String]) -> String {
    let mut clean = msg.trim().to_string();
    if clean.is_empty() {
        clean = "Error desconocido".to_string();
    }
    for s in secrets {
        if s.len() >= 6 {
            clean = clean.replace(s.as_str(), "[REDACTED]");
        }
    }
    clean.chars().take(500).collect()
}

fn clip_reply(text: &str) -> String {
    let t = text.trim();
    if t.chars().count() > MAX_REPLY_CHARS {
        let head: String = t.chars().take(MAX_REPLY_CHARS).collect();
        format!("{head}\n… [respuesta truncada]")
    } else {
        t.to_string()
    }
}

fn encode_model_segment(model: &str) -> String {
    let mut out = String::with_capacity(model.len());
    for b in model.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn normalize_history(val: Option<&Value>) -> Vec<HistoryMsg> {
    let Some(arr) = val.and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut msgs = Vec::new();
    for item in arr {
        let Some(role) = item.get("role").and_then(Value::as_str) else {
            continue;
        };
        if role != "user" && role != "assistant" {
            continue;
        }
        let content = match item.get("content") {
            Some(Value::String(s)) => s.trim().to_string(),
            Some(v) => v.to_string().trim().to_string(),
            None => String::new(),
        };
        if content.is_empty() {
            continue;
        }
        let clipped: String = content.chars().take(MAX_REPLY_CHARS).collect();
        msgs.push(HistoryMsg {
            role: role.to_string(),
            content: clipped,
        });
    }
    if msgs.len() > MAX_HISTORY_MSGS {
        msgs.split_off(msgs.len() - MAX_HISTORY_MSGS)
    } else {
        msgs
    }
}

fn make_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(10))
        .timeout_read(Duration::from_secs(REQUEST_TIMEOUT_SEC))
        .timeout_write(Duration::from_secs(15))
        .timeout(Duration::from_secs(REQUEST_TIMEOUT_SEC))
        .build()
}

fn read_json_limited(resp: ureq::Response, limit: u64) -> Result<Value, String> {
    let mut buf = Vec::new();
    resp.into_reader()
        .take(limit)
        .read_to_end(&mut buf)
        .map_err(|e| format!("Error de lectura HTTP: {e}"))?;
    let text = String::from_utf8_lossy(&buf);
    serde_json::from_str(&text).map_err(|e| format!("Respuesta JSON inválida: {e}"))
}

fn parse_http_error(code: u16, status_text: String, resp: ureq::Response, secrets: &[String]) -> String {
    let mut buf = Vec::new();
    if resp.into_reader().take(MAX_ERR_BYTES).read_to_end(&mut buf).is_ok() {
        let text = String::from_utf8_lossy(&buf);
        if let Ok(data) = serde_json::from_str::<Value>(&text) {
            if let Some(err) = data.get("error") {
                if let Some(msg) = err
                    .get("message")
                    .and_then(Value::as_str)
                    .or_else(|| err.get("status").and_then(Value::as_str))
                {
                    return sanitize_error(&format!("HTTP {code}: {msg}"), secrets);
                }
                if let Some(s) = err.as_str() {
                    if !s.is_empty() {
                        return sanitize_error(&format!("HTTP {code}: {s}"), secrets);
                    }
                }
            }
        }
    }
    sanitize_error(&format!("HTTP {code}: {status_text}"), secrets)
}

fn map_ureq_err(err: ureq::Error, provider: &str, secrets: &[String]) -> String {
    match err {
        ureq::Error::Status(code, resp) => {
            let status_text = resp.status_text().to_string();
            parse_http_error(code, status_text, resp, secrets)
        }
        ureq::Error::Transport(t) => {
            let msg = t.to_string();
            let lower = msg.to_lowercase();
            if lower.contains("timed out") || lower.contains("timeout") {
                format!("Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s) al contactar al modelo.")
            } else if provider == "ollama" {
                "Ollama no responde en 127.0.0.1:11434. Inicia el servicio primero.".to_string()
            } else {
                sanitize_error(&format!("Error de conexión: {msg}"), secrets)
            }
        }
    }
}

fn call_gemini(model: &str, history: &[HistoryMsg], api_key: &str, secrets: &[String]) -> Result<String, String> {
    if api_key.is_empty() {
        return Err("Falta la API key de Google AI Studio. Configúrala en Ajustes.".to_string());
    }
    let safe_model = encode_model_segment(model);
    let url = format!("https://generativelanguage.googleapis.com/v1beta/models/{safe_model}:generateContent");
    let contents: Vec<Value> = history
        .iter()
        .map(|m| {
            json!({
                "role": if m.role == "user" { "user" } else { "model" },
                "parts": [{ "text": m.content }]
            })
        })
        .collect();

    let resp = make_agent()
        .post(&url)
        .set("Content-Type", "application/json")
        .set("x-goog-api-key", api_key)
        .send_json(json!({ "contents": contents }))
        .map_err(|e| map_ureq_err(e, "gemini", secrets))?;

    let data = read_json_limited(resp, MAX_RESP_BYTES)?;
    let candidates = data.get("candidates").and_then(Value::as_array);
    let Some(cands) = candidates.filter(|c| !c.is_empty()) else {
        if let Some(reason) = data
            .get("promptFeedback")
            .and_then(|f| f.get("blockReason"))
            .and_then(Value::as_str)
        {
            return Err(format!("Respuesta bloqueada por Gemini ({reason})."));
        }
        return Err("Gemini no devolvió candidatos de respuesta.".to_string());
    };

    let first = &cands[0];
    let parts = first
        .get("content")
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array);

    let mut texts = Vec::new();
    let mut saw_thought = false;
    if let Some(list) = parts {
        for p in list {
            if p.get("thought").and_then(Value::as_bool) == Some(true) {
                saw_thought = true;
                continue;
            }
            if let Some(t) = p.get("text").and_then(Value::as_str) {
                if !t.trim().is_empty() {
                    texts.push(t);
                }
            }
        }
    }

    let reply = clip_reply(&texts.join("\n"));
    if reply.is_empty() {
        if let Some(finish) = first.get("finishReason").and_then(Value::as_str) {
            if finish != "STOP" {
                return Err(format!("Gemini no devolvió texto (finishReason: {finish})."));
            }
        }
        if saw_thought {
            return Err(
                "Gemini solo devolvió partes de razonamiento (thought) sin respuesta final."
                    .to_string(),
            );
        }
        return Err("Gemini devolvió una respuesta vacía.".to_string());
    }
    Ok(reply)
}

fn call_openrouter(model: &str, history: &[HistoryMsg], api_key: &str, secrets: &[String]) -> Result<String, String> {
    if api_key.is_empty() {
        return Err("Falta la API key de OpenRouter. Configúrala en Ajustes.".to_string());
    }
    let resp = make_agent()
        .post("https://openrouter.ai/api/v1/chat/completions")
        .set("Content-Type", "application/json")
        .set("Authorization", &format!("Bearer {api_key}"))
        .set("HTTP-Referer", "https://github.com/Brayan040606/arch-hyprland-dotfiles")
        .set("X-Title", "Quickshell AI Chat")
        .send_json(json!({ "model": model, "messages": history }))
        .map_err(|e| map_ureq_err(e, "openrouter", secrets))?;

    let data = read_json_limited(resp, MAX_RESP_BYTES)?;
    let Some(choices) = data.get("choices").and_then(Value::as_array).filter(|c| !c.is_empty()) else {
        return Err("OpenRouter no devolvió ninguna respuesta.".to_string());
    };
    let content = choices[0].get("message").and_then(|m| m.get("content"));
    let reply = match content {
        Some(Value::Array(arr)) => {
            let parts: Vec<&str> = arr
                .iter()
                .filter_map(|c| c.get("text").and_then(Value::as_str))
                .collect();
            clip_reply(&parts.join("\n"))
        }
        Some(Value::String(s)) => clip_reply(s),
        _ => String::new(),
    };
    if reply.is_empty() {
        return Err("El modelo devolvió una respuesta vacía.".to_string());
    }
    Ok(reply)
}

fn call_ollama(model: &str, history: &[HistoryMsg], secrets: &[String]) -> Result<String, String> {
    let resp = make_agent()
        .post("http://127.0.0.1:11434/api/chat")
        .set("Content-Type", "application/json")
        .send_json(json!({ "model": model, "messages": history, "stream": false }))
        .map_err(|e| map_ureq_err(e, "ollama", secrets))?;

    let data = read_json_limited(resp, MAX_RESP_BYTES)?;
    if let Some(err) = data.get("error").and_then(Value::as_str) {
        return Err(format!("Ollama: {err}"));
    }
    let reply = data
        .get("message")
        .and_then(|m| m.get("content"))
        .and_then(Value::as_str)
        .map(clip_reply)
        .unwrap_or_default();
    if reply.is_empty() {
        return Err("Ollama devolvió una respuesta vacía.".to_string());
    }
    Ok(reply)
}

fn read_and_remove_input(file_arg: Option<&str>) -> Result<String, String> {
    if let Some(path_str) = file_arg {
        let p = Path::new(path_str);
        if p.exists() {
            let _ = fs::set_permissions(p, fs::Permissions::from_mode(0o600));
        }
        let content = fs::read_to_string(p).map_err(|e| format!("No se pudo leer temporal: {e}"));
        let _ = fs::remove_file(p);
        content
    } else {
        let mut line = String::new();
        io::stdin()
            .lock()
            .read_line(&mut line)
            .map_err(|e| format!("Error al leer stdin: {e}"))?;
        Ok(line)
    }
}

pub fn run(args: &[String]) {
    if let Some(first) = args.first() {
        if first == "--load-config" {
            let cfg = load_config();
            emit(json!({
                "ok": true,
                "geminiKey": cfg.gemini_key,
                "openrouterKey": cfg.openrouter_key,
                "selectedProvider": cfg.selected_provider,
                "selectedModel": cfg.selected_model,
            }));
            return;
        }
        if first == "--save-config" {
            let file_arg = args.get(1).map(String::as_str);
            let res = read_and_remove_input(file_arg).and_then(|raw| {
                if raw.trim().is_empty() {
                    save_config_secure(&json!({}))
                } else {
                    let parsed: Value =
                        serde_json::from_str(&raw).map_err(|e| format!("JSON inválido: {e}"))?;
                    if !parsed.is_object() {
                        return Err("Formato inválido.".to_string());
                    }
                    save_config_secure(&parsed)
                }
            });
            match res {
                Ok(()) => emit(json!({ "ok": true })),
                Err(e) => emit(json!({ "ok": false, "error": sanitize_error(&e, &[]) })),
            }
            return;
        }
    }

    let file_arg = args.first().map(String::as_str);
    let raw = match read_and_remove_input(file_arg) {
        Ok(s) => s,
        Err(e) => {
            emit(json!({ "ok": false, "error": sanitize_error(&e, &[]) }));
            return;
        }
    };

    if raw.trim().is_empty() {
        emit(json!({ "ok": false, "error": "Entrada JSON vacía." }));
        return;
    }

    let req: Value = match serde_json::from_str::<Value>(&raw) {
        Ok(v) if v.is_object() => v,
        Ok(_) => {
            emit(json!({ "ok": false, "error": "Entrada JSON inválida." }));
            return;
        }
        Err(e) => {
            emit(json!({ "ok": false, "error": format!("JSON inválido: {e}") }));
            return;
        }
    };

    let provider = req
        .get("provider")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_lowercase();
    let model = req
        .get("model")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let history = normalize_history(req.get("history"));

    if model.is_empty() {
        emit(json!({ "ok": false, "error": "No se especificó ningún modelo." }));
        return;
    }
    if history.is_empty() {
        emit(json!({ "ok": false, "error": "El historial está vacío." }));
        return;
    }

    let cfg = load_config();
    let req_key = req
        .get("apiKey")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();

    let (tx, rx) = sync_channel(1);
    thread::spawn(move || {
        let result = match provider.as_str() {
            "gemini" => {
                let key = if !req_key.is_empty() {
                    req_key
                } else {
                    cfg.gemini_key
                };
                let secrets = vec![key.clone()];
                call_gemini(&model, &history, &key, &secrets)
            }
            "openrouter" => {
                let key = if !req_key.is_empty() {
                    req_key
                } else {
                    cfg.openrouter_key
                };
                let secrets = vec![key.clone()];
                call_openrouter(&model, &history, &key, &secrets)
            }
            "ollama" => call_ollama(&model, &history, &[]),
            other => Err(format!("Proveedor no soportado: {other}")),
        };
        let _ = tx.send(result);
    });

    match rx.recv_timeout(Duration::from_secs(REQUEST_TIMEOUT_SEC)) {
        Ok(Ok(reply)) => emit(json!({ "ok": true, "reply": reply })),
        Ok(Err(err)) => emit(json!({ "ok": false, "error": err })),
        Err(RecvTimeoutError::Timeout) => {
            emit(json!({
                "ok": false,
                "error": format!("Tiempo de espera agotado ({REQUEST_TIMEOUT_SEC} s) al contactar al modelo.")
            }));
            std::process::exit(0);
        }
        Err(RecvTimeoutError::Disconnected) => {
            emit(json!({ "ok": false, "error": "Error interno en hilo de petición." }));
        }
    }
}

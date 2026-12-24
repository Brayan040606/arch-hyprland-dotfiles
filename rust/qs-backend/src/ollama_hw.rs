use crate::sysinfo::read_meminfo_kb;
use serde::Serialize;
use serde_json::Value;
use std::env;
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::Duration;

const RECOMMENDED: &[(&str, &str, u64)] = &[
    ("gemma3:1b", "0.8 GB", 1500),
    ("llama3.2:3b", "2.0 GB", 2800),
    ("qwen3:4b", "2.6 GB", 3400),
    ("gemma3:4b", "3.3 GB", 4000),
    ("deepseek-r1:7b", "4.7 GB", 5800),
    ("qwen3:8b", "5.2 GB", 6400),
];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct RecommendedModel {
    name: String,
    size: String,
    req_mb: u64,
    req_gb: String,
    status: String,
    note: String,
    installed: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct OllamaHwOut {
    ollama_installed: bool,
    ollama_running: bool,
    ram_total_mb: u64,
    ram_avail_mb: u64,
    has_gpu: bool,
    gpu_name: String,
    vram_total_mb: u64,
    vram_free_mb: u64,
    installed: Vec<String>,
    recommended: Vec<RecommendedModel>,
}

fn which(bin: &str) -> bool {
    let Some(paths) = env::var_os("PATH") else {
        return false;
    };
    env::split_paths(&paths).any(|dir| {
        let p = dir.join(bin);
        p.is_file() && is_executable(&p)
    })
}

fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    path.metadata()
        .map(|m| (m.permissions().mode() & 0o111) != 0)
        .unwrap_or(false)
}

fn read_gpu() -> (bool, String, u64, u64) {
    if !which("nvidia-smi") {
        return (false, String::new(), 0, 0);
    }
    let Ok(out) = Command::new("nvidia-smi")
        .args([
            "--query-gpu=name,memory.total,memory.free",
            "--format=csv,noheader,nounits",
        ])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    else {
        return (false, String::new(), 0, 0);
    };
    if !out.status.success() {
        return (false, String::new(), 0, 0);
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let Some(line) = text.lines().next() else {
        return (false, String::new(), 0, 0);
    };
    let parts: Vec<&str> = line.split(',').map(str::trim).collect();
    if parts.len() >= 3 {
        let total = parts[1].parse::<f64>().unwrap_or(0.0).max(0.0) as u64;
        let free = parts[2].parse::<f64>().unwrap_or(0.0).max(0.0) as u64;
        return (true, parts[0].to_string(), total, free);
    }
    (false, String::new(), 0, 0)
}

fn read_ollama() -> (bool, bool, Vec<String>) {
    let installed_bin = which("ollama");
    let agent = ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_millis(800))
        .timeout_read(Duration::from_millis(1200))
        .timeout(Duration::from_millis(1500))
        .build();
    match agent.get("http://127.0.0.1:11434/api/tags").call() {
        Ok(resp) => {
            let Ok(data) = resp.into_json::<Value>() else {
                return (installed_bin, false, Vec::new());
            };
            let models = data
                .get("models")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|e| e.get("name").and_then(Value::as_str).map(str::to_string))
                        .collect::<Vec<String>>()
                })
                .unwrap_or_default();
            (installed_bin, true, models)
        }
        Err(_) => (installed_bin, false, Vec::new()),
    }
}

fn is_model_installed(target: &str, installed_list: &[String]) -> bool {
    let latest = format!("{target}:latest");
    installed_list.iter().any(|m| m == target || m == &latest)
}

fn evaluate(req_mb: u64, ram_total: u64, has_gpu: bool, vram_total: u64) -> (&'static str, &'static str) {
    if has_gpu && vram_total >= req_mb + 700 {
        ("green", "Fluido en GPU")
    } else if !has_gpu && ram_total >= req_mb + 3500 {
        ("green", "Fluido en RAM")
    } else if has_gpu && vram_total >= req_mb {
        ("orange", "Ajustado en GPU")
    } else if ram_total >= req_mb + 2200 {
        ("orange", if has_gpu { "Híbrido GPU/RAM" } else { "Justo en RAM" })
    } else {
        ("red", "Poca memoria")
    }
}

pub fn run() {
    let (ram_total_kb, ram_avail_kb) = read_meminfo_kb();
    let ram_total_mb = ram_total_kb / 1024;
    let ram_avail_mb = ram_avail_kb / 1024;
    let (has_gpu, gpu_name, vram_total_mb, vram_free_mb) = read_gpu();
    let (ollama_installed, ollama_running, installed) = read_ollama();

    let recommended = RECOMMENDED
        .iter()
        .map(|&(name, size, req_mb)| {
            let (status, note) = evaluate(req_mb, ram_total_mb, has_gpu, vram_total_mb);
            RecommendedModel {
                name: name.to_string(),
                size: size.to_string(),
                req_mb,
                req_gb: format!("{:.1} GB", req_mb as f64 / 1024.0),
                status: status.to_string(),
                note: note.to_string(),
                installed: is_model_installed(name, &installed),
            }
        })
        .collect();

    let out = OllamaHwOut {
        ollama_installed,
        ollama_running,
        ram_total_mb,
        ram_avail_mb,
        has_gpu,
        gpu_name,
        vram_total_mb,
        vram_free_mb,
        installed,
        recommended,
    };
    if let Ok(json) = serde_json::to_string(&out) {
        println!("{json}");
    }
}

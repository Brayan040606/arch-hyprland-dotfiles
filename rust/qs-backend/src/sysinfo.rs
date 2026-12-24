use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use std::env;
use std::ffi::CString;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Serialize)]
struct DiskEntry {
    mount: String,
    used: String,
    total: String,
    pct: u64,
}

#[derive(Serialize)]
struct ProcEntry {
    name: String,
    cpu: f64,
    mem: f64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct SysinfoOut {
    disks: Vec<DiskEntry>,
    uptime: String,
    kernel: String,
    packages: String,
    top_cpu: Vec<ProcEntry>,
    top_mem: Vec<ProcEntry>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct MetricsOut {
    cpu: u64,
    ram_pct: u64,
    ram_used: String,
    ram_total: String,
    temp: i64,
    net_state: String,
    net_name: String,
    rx_kbps: u64,
    tx_kbps: u64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct BarOut {
    has_bright: bool,
    bright_pct: u64,
    net_state: String,
    net_name: String,
    net_signal: u64,
    net_ip: String,
    has_battery: bool,
    bat_pct: u64,
    bat_state: String,
    bat_watts: f64,
    bat_time: String,
}

#[derive(Serialize, Deserialize, Default)]
struct BarState {
    net_cache: Option<(String, String, String, f64)>,
}

#[derive(Serialize, Deserialize, Default)]
struct ProcSnapshot {
    uptime: f64,
    ticks: BTreeMap<u32, u64>,
}

#[derive(Serialize, Deserialize, Default)]
struct MetricsState {
    cpu: Option<[u64; 2]>,
    net: Option<(String, u64, u64, f64)>,
    ssid_cache: Option<(String, String, f64)>,
}

#[derive(Serialize, Deserialize)]
struct PkgCache {
    ts: f64,
    count: usize,
}

fn runtime_dir() -> PathBuf {
    let base = env::var("XDG_RUNTIME_DIR").ok().filter(|s| !s.is_empty());
    PathBuf::from(base.unwrap_or_else(|| "/tmp".to_string()))
}

fn unix_secs() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn unescape_mount(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\' && i + 3 < bytes.len() {
            let oct = &bytes[i + 1..i + 4];
            if oct.iter().all(|b| (b'0'..=b'7').contains(b)) {
                let val = ((oct[0] - b'0') as u8) * 64
                    + ((oct[1] - b'0') as u8) * 8
                    + ((oct[2] - b'0') as u8);
                out.push(val as char);
                i += 4;
                continue;
            }
        }
        out.push(bytes[i] as char);
        i += 1;
    }
    out
}

fn human_gb(nbytes: u64) -> String {
    let gb = (nbytes as f64) / (1024.0 * 1024.0 * 1024.0);
    if gb >= 100.0 {
        format!("{gb:.0}G")
    } else if gb >= 10.0 {
        format!("{gb:.1}G")
    } else {
        format!("{gb:.2}G")
    }
}

fn read_disks() -> Vec<DiskEntry> {
    let excluded_fs: HashSet<&str> = [
        "tmpfs", "devtmpfs", "squashfs", "overlay", "efivarfs", "vfat", "proc", "sysfs",
        "cgroup", "cgroup2", "devpts", "mqueue", "hugetlbfs", "autofs", "pstore", "bpf",
        "tracefs", "debugfs", "securityfs", "configfs", "fusectl", "ramfs", "nsfs",
    ]
    .into_iter()
    .collect();
    let excluded_prefixes = [
        "/boot", "/efi", "/.snapshots", "/var/cache", "/var/log", "/run", "/sys", "/proc", "/dev",
    ];

    let Ok(mounts) = fs::read_to_string("/proc/mounts") else {
        return Vec::new();
    };

    let mut candidates: Vec<(String, String)> = Vec::new();
    for line in mounts.lines() {
        let mut parts = line.split_whitespace();
        let (Some(dev), Some(mount_raw), Some(fstype)) =
            (parts.next(), parts.next(), parts.next())
        else {
            continue;
        };
        if !dev.starts_with("/dev/") || excluded_fs.contains(fstype) {
            continue;
        }
        let mount = unescape_mount(mount_raw);
        if excluded_prefixes.iter().any(|p| mount.starts_with(p)) {
            continue;
        }
        candidates.push((dev.to_string(), mount));
    }

    // Prioriza "/" antes de deduplicar dispositivos/montajes (Btrfs subvolumes)
    candidates.sort_by(|a, b| (a.1 != "/", &a.1).cmp(&(b.1 != "/", &b.1)));

    let mut seen_mounts = HashSet::new();
    let mut seen_devs = HashSet::new();
    let mut disks = Vec::new();

    for (dev, mount) in candidates {
        if seen_mounts.contains(&mount) {
            continue;
        }
        if seen_devs.contains(&dev) && mount != "/" {
            continue;
        }
        let Ok(c_mount) = CString::new(mount.as_str()) else {
            continue;
        };
        let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(c_mount.as_ptr(), &mut stat) } != 0 {
            continue;
        }
        let frsize = if stat.f_frsize > 0 {
            stat.f_frsize as u64
        } else {
            stat.f_bsize as u64
        };
        let total = (stat.f_blocks as u64).saturating_mul(frsize);
        if total == 0 {
            continue;
        }
        let free = (stat.f_bfree as u64).saturating_mul(frsize);
        let used = total.saturating_sub(free);
        let pct = ((100.0 * used as f64) / total as f64).round().clamp(0.0, 100.0) as u64;

        seen_mounts.insert(mount.clone());
        seen_devs.insert(dev);
        disks.push(DiskEntry {
            mount,
            used: human_gb(used),
            total: human_gb(total),
            pct,
        });
        if disks.len() >= 3 {
            break;
        }
    }

    disks
}

fn read_uptime_secs() -> Option<f64> {
    let raw = fs::read_to_string("/proc/uptime").ok()?;
    raw.split_whitespace().next()?.parse::<f64>().ok()
}

fn format_uptime(secs_opt: Option<f64>) -> String {
    let Some(secs_f) = secs_opt else {
        return "--".to_string();
    };
    let secs = secs_f.max(0.0) as u64;
    let days = secs / 86400;
    let rem = secs % 86400;
    let hours = rem / 3600;
    let mins = (rem % 3600) / 60;
    if days > 0 {
        format!("{days}d {hours}h {mins}m")
    } else if hours > 0 {
        format!("{hours}h {mins}m")
    } else {
        format!("{mins}m")
    }
}

fn read_kernel() -> String {
    fs::read_to_string("/proc/sys/kernel/osrelease")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "--".to_string())
}

fn read_packages() -> String {
    let cache_path = Path::new("/tmp/qs-pkgcount.json");
    let now = unix_secs();
    if let Ok(raw) = fs::read_to_string(cache_path) {
        if let Ok(c) = serde_json::from_str::<PkgCache>(&raw) {
            if now >= c.ts && (now - c.ts) < 60.0 {
                return c.count.to_string();
            }
        }
    }
    let Ok(entries) = fs::read_dir("/var/lib/pacman/local") else {
        return "--".to_string();
    };
    let count = entries
        .filter_map(Result::ok)
        .filter(|e| e.file_type().map(|t| t.is_dir()).unwrap_or(false))
        .count();
    if let Ok(encoded) = serde_json::to_string(&PkgCache { ts: now, count }) {
        let _ = fs::write(cache_path, encoded);
    }
    count.to_string()
}

pub fn read_meminfo_kb() -> (u64, u64) {
    let Ok(raw) = fs::read_to_string("/proc/meminfo") else {
        return (0, 0);
    };
    let mut total_kb = 0u64;
    let mut avail_kb = 0u64;
    let mut free_kb = 0u64;
    let mut has_avail = false;
    for line in raw.lines() {
        if let Some(rest) = line.strip_prefix("MemTotal:") {
            total_kb = rest.split_whitespace().next().and_then(|v| v.parse().ok()).unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("MemAvailable:") {
            avail_kb = rest.split_whitespace().next().and_then(|v| v.parse().ok()).unwrap_or(0);
            has_avail = true;
        } else if let Some(rest) = line.strip_prefix("MemFree:") {
            free_kb = rest.split_whitespace().next().and_then(|v| v.parse().ok()).unwrap_or(0);
        }
    }
    if !has_avail {
        avail_kb = free_kb;
    }
    (total_kb, avail_kb)
}

fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}

fn read_top_procs(uptime_secs: f64, mem_total_kb: u64) -> (Vec<ProcEntry>, Vec<ProcEntry>) {
    let clk_tck = unsafe { libc::sysconf(libc::_SC_CLK_TCK) }.max(1) as f64;
    let page_size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) }.max(4096) as u64;
    let mem_total_bytes = (mem_total_kb.saturating_mul(1024)).max(1) as f64;
    let self_pid = std::process::id();
    let parent_pid = unsafe { libc::getppid() as u32 };

    let snap_path = runtime_dir().join("qs-sysinfo-proc.json");
    let prev_snap: Option<ProcSnapshot> = fs::read_to_string(&snap_path)
        .ok()
        .and_then(|raw| serde_json::from_str(&raw).ok());
    let delta_dt = prev_snap
        .as_ref()
        .map(|s| uptime_secs - s.uptime)
        .filter(|dt| (0.15..=15.0).contains(dt));

    let Ok(entries) = fs::read_dir("/proc") else {
        return (Vec::new(), Vec::new());
    };

    let mut new_ticks = BTreeMap::new();
    let mut rows: Vec<ProcEntry> = Vec::new();

    for entry in entries.filter_map(Result::ok) {
        let Ok(name_os) = entry.file_name().into_string() else {
            continue;
        };
        if !name_os.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let Ok(pid) = name_os.parse::<u32>() else {
            continue;
        };
        let stat_path = entry.path().join("stat");
        let Ok(stat_raw) = fs::read_to_string(stat_path) else {
            continue;
        };
        let (Some(lp), Some(rp)) = (stat_raw.find('('), stat_raw.rfind(')')) else {
            continue;
        };
        if rp <= lp || rp + 2 > stat_raw.len() {
            continue;
        }
        let comm: String = stat_raw[lp + 1..rp].trim().chars().take(22).collect();
        let fields: Vec<&str> = stat_raw[rp + 2..].split_whitespace().collect();
        if fields.len() <= 21 {
            continue;
        }
        let ppid = fields[1].parse::<u32>().unwrap_or(0);
        if pid == self_pid || pid == parent_pid || ppid == self_pid {
            continue;
        }
        let utime = fields[11].parse::<u64>().unwrap_or(0);
        let stime = fields[12].parse::<u64>().unwrap_or(0);
        let starttime = fields[19].parse::<u64>().unwrap_or(0);
        let rss_pages = fields[21].parse::<u64>().unwrap_or(0);

        let total_ticks = utime.saturating_add(stime);
        new_ticks.insert(pid, total_ticks);

        let cpu_pct = if let (Some(dt), Some(prev)) = (delta_dt, prev_snap.as_ref()) {
            if let Some(&old_ticks) = prev.ticks.get(&pid) {
                ((total_ticks.saturating_sub(old_ticks)) as f64 / (dt * clk_tck)) * 100.0
            } else {
                let elapsed = (uptime_secs - (starttime as f64 / clk_tck)).max(0.05);
                ((total_ticks as f64 / clk_tck) / elapsed) * 100.0
            }
        } else {
            let elapsed = (uptime_secs - (starttime as f64 / clk_tck)).max(0.05);
            ((total_ticks as f64 / clk_tck) / elapsed) * 100.0
        };

        let mem_pct = ((rss_pages.saturating_mul(page_size)) as f64 / mem_total_bytes) * 100.0;
        rows.push(ProcEntry {
            name: comm,
            cpu: round1(cpu_pct.max(0.0)),
            mem: round1(mem_pct.clamp(0.0, 100.0)),
        });
    }

    if let Ok(encoded) = serde_json::to_string(&ProcSnapshot {
        uptime: uptime_secs,
        ticks: new_ticks,
    }) {
        let _ = fs::write(snap_path, encoded);
    }

    rows.sort_by(|a, b| b.cpu.total_cmp(&a.cpu));
    let top_cpu: Vec<ProcEntry> = rows
        .iter()
        .take(5)
        .map(|r| ProcEntry {
            name: r.name.clone(),
            cpu: r.cpu,
            mem: r.mem,
        })
        .collect();

    rows.sort_by(|a, b| b.mem.total_cmp(&a.mem));
    let top_mem: Vec<ProcEntry> = rows.into_iter().take(5).collect();

    (top_cpu, top_mem)
}

pub fn run_sysinfo() {
    let uptime_opt = read_uptime_secs();
    let (mem_total_kb, _) = read_meminfo_kb();
    let (top_cpu, top_mem) = read_top_procs(uptime_opt.unwrap_or(0.0), mem_total_kb);
    let out = SysinfoOut {
        disks: read_disks(),
        uptime: format_uptime(uptime_opt),
        kernel: read_kernel(),
        packages: read_packages(),
        top_cpu,
        top_mem,
    };
    if let Ok(json) = serde_json::to_string(&out) {
        println!("{json}");
    }
}

fn read_cpu_pct(prev: &mut MetricsState) -> u64 {
    let Ok(raw) = fs::read_to_string("/proc/stat") else {
        return 0;
    };
    let Some(first) = raw.lines().next() else {
        return 0;
    };
    let nums: Vec<u64> = first
        .split_whitespace()
        .skip(1)
        .filter_map(|v| v.parse().ok())
        .collect();
    if nums.len() < 4 {
        return 0;
    }
    let idle = nums[3].saturating_add(*nums.get(4).unwrap_or(&0));
    let total: u64 = nums.iter().copied().sum();
    let mut pct = 0u64;
    if let Some([prev_idle, prev_total]) = prev.cpu {
        let dt = total.saturating_sub(prev_total);
        let di = idle.saturating_sub(prev_idle);
        if dt > 0 {
            pct = ((100.0 * (dt.saturating_sub(di)) as f64) / dt as f64)
                .round()
                .clamp(0.0, 100.0) as u64;
        }
    }
    prev.cpu = Some([idle, total]);
    pct
}

fn read_cpu_temp() -> i64 {
    let priority = ["coretemp", "k10temp", "zenpower", "cpu_thermal", "acpitz"];
    let mut found: BTreeMap<String, f64> = BTreeMap::new();
    let Ok(entries) = fs::read_dir("/sys/class/hwmon") else {
        return -1;
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(Result::ok)
        .map(|e| e.path())
        .collect();
    dirs.sort();

    for hw in dirs {
        let Ok(name_raw) = fs::read_to_string(hw.join("name")) else {
            continue;
        };
        let name = name_raw.trim();
        if !priority.contains(&name) || found.contains_key(name) {
            continue;
        }
        let Ok(files) = fs::read_dir(&hw) else {
            continue;
        };
        let mut max_temp: Option<f64> = None;
        for f in files.filter_map(Result::ok) {
            let fname = f.file_name();
            let Some(fs_name) = fname.to_str() else {
                continue;
            };
            if !(fs_name.starts_with("temp") && fs_name.ends_with("_input")) {
                continue;
            }
            if let Ok(val_raw) = fs::read_to_string(f.path()) {
                if let Ok(millic) = val_raw.trim().parse::<f64>() {
                    let c = millic / 1000.0;
                    if c > 5.0 && c < 125.0 {
                        max_temp = Some(max_temp.map_or(c, |m| m.max(c)));
                    }
                }
            }
        }
        if let Some(t) = max_temp {
            found.insert(name.to_string(), t);
        }
    }

    for p in priority {
        if let Some(&t) = found.get(p) {
            return t.round() as i64;
        }
    }
    -1
}

fn fetch_wifi_ssid(iface: &str) -> Option<String> {
    let out = Command::new("nmcli")
        .args(["-t", "-f", "GENERAL.CONNECTION", "dev", "show", iface])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        if let Some(ssid) = line.strip_prefix("GENERAL.CONNECTION:") {
            let clean = ssid.trim();
            if !clean.is_empty() && clean != "--" {
                return Some(clean.to_string());
            }
        }
    }
    None
}

fn read_network(state: &mut MetricsState, now_secs: f64) -> (String, String, u64, u64) {
    let Ok(entries) = fs::read_dir("/sys/class/net") else {
        return ("off".to_string(), "Sin red".to_string(), 0, 0);
    };
    let mut ifaces: Vec<PathBuf> = entries.filter_map(Result::ok).map(|e| e.path()).collect();
    ifaces.sort();

    let mut active: Option<(PathBuf, String)> = None;
    for path in ifaces {
        let Some(name) = path.file_name().and_then(|n| n.to_str()).map(|s| s.to_string()) else {
            continue;
        };
        if name == "lo"
            || name.starts_with("veth")
            || name.starts_with("docker")
            || name.starts_with("br-")
            || name.starts_with("virbr")
        {
            continue;
        }
        let op = fs::read_to_string(path.join("operstate")).unwrap_or_default();
        if op.trim() == "up" {
            active = Some((path, name));
            break;
        }
    }

    let Some((iface_path, iname)) = active else {
        state.net = None;
        return ("off".to_string(), "Sin red".to_string(), 0, 0);
    };

    let is_wifi = iface_path.join("wireless").exists();
    let net_state = if is_wifi { "wifi" } else { "eth" }.to_string();
    let mut net_name = iname.clone();

    if is_wifi {
        let cached = state.ssid_cache.as_ref().and_then(|(ci, cs, ts)| {
            if ci == &iname && now_secs >= *ts && (now_secs - *ts) < 10.0 {
                Some(cs.clone())
            } else {
                None
            }
        });
        if let Some(ssid) = cached {
            net_name = ssid;
        } else {
            if let Some(ssid) = fetch_wifi_ssid(&iname) {
                net_name = ssid.clone();
                state.ssid_cache = Some((iname.clone(), ssid, now_secs));
            }
        }
    }

    let rx_b: u64 = fs::read_to_string(iface_path.join("statistics/rx_bytes"))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0);
    let tx_b: u64 = fs::read_to_string(iface_path.join("statistics/tx_bytes"))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0);

    let mut rx_kbps = 0u64;
    let mut tx_kbps = 0u64;
    if let Some((ref prev_iface, prev_rx, prev_tx, prev_ts)) = state.net {
        let dt = now_secs - prev_ts;
        if prev_iface == &iname && dt > 0.2 {
            rx_kbps = ((rx_b.saturating_sub(prev_rx)) as f64 / 1024.0 / dt).round().max(0.0) as u64;
            tx_kbps = ((tx_b.saturating_sub(prev_tx)) as f64 / 1024.0 / dt).round().max(0.0) as u64;
        }
    }
    state.net = Some((iname, rx_b, tx_b, now_secs));
    (net_state, net_name, rx_kbps, tx_kbps)
}

pub fn run_metrics() {
    let state_path = runtime_dir().join("qs-metrics-state.json");
    let mut state: MetricsState = fs::read_to_string(&state_path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();

    let now_secs = read_uptime_secs().unwrap_or_else(unix_secs);
    let cpu = read_cpu_pct(&mut state);
    let (ram_total_kb, ram_avail_kb) = read_meminfo_kb();
    let ram_used_kb = ram_total_kb.saturating_sub(ram_avail_kb);
    let ram_pct = if ram_total_kb > 0 {
        ((100.0 * ram_used_kb as f64) / ram_total_kb as f64).round() as u64
    } else {
        0
    };
    let ram_used = format!("{:.1}", ram_used_kb as f64 / (1024.0 * 1024.0));
    let ram_total = format!("{:.1}", ram_total_kb as f64 / (1024.0 * 1024.0));
    let temp = read_cpu_temp();
    let (net_state, net_name, rx_kbps, tx_kbps) = read_network(&mut state, now_secs);

    if let Ok(encoded) = serde_json::to_string(&state) {
        let _ = fs::write(state_path, encoded);
    }

    let out = MetricsOut {
        cpu,
        ram_pct,
        ram_used,
        ram_total,
        temp,
        net_state,
        net_name,
        rx_kbps,
        tx_kbps,
    };
    if let Ok(json) = serde_json::to_string(&out) {
        println!("{json}");
    }
}

fn read_u64_file(path: &Path) -> Option<u64> {
    fs::read_to_string(path).ok()?.trim().parse::<u64>().ok()
}

fn read_backlight() -> (bool, u64) {
    let Ok(entries) = fs::read_dir("/sys/class/backlight") else {
        return (false, 0);
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(Result::ok)
        .map(|e| e.path())
        .collect();
    dirs.sort();
    for dir in dirs {
        let (Some(cur), Some(max)) = (
            read_u64_file(&dir.join("brightness")),
            read_u64_file(&dir.join("max_brightness")),
        ) else {
            continue;
        };
        if max > 0 {
            let pct = ((100.0 * cur as f64) / max as f64)
                .round()
                .clamp(0.0, 100.0) as u64;
            return (true, pct);
        }
    }
    (false, 0)
}

fn read_wireless_signal(iface: &str) -> u64 {
    let Ok(raw) = fs::read_to_string("/proc/net/wireless") else {
        return 75;
    };
    let prefix = format!("{iface}:");
    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with(&prefix) {
            if let Some(tok) = trimmed.split_whitespace().nth(2) {
                let clean = tok.trim_end_matches('.');
                if let Ok(qual) = clean.parse::<f64>() {
                    return ((qual / 70.0) * 100.0).round().clamp(0.0, 100.0) as u64;
                }
            }
        }
    }
    75
}

fn fetch_net_details(iface: &str) -> (String, String) {
    let mut ssid = String::new();
    let mut ip = String::new();
    let Ok(out) = Command::new("nmcli")
        .args(["-t", "-f", "GENERAL.CONNECTION,IP4.ADDRESS", "dev", "show", iface])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    else {
        return (ssid, ip);
    };
    if !out.status.success() {
        return (ssid, ip);
    }
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        if let Some(val) = line.strip_prefix("GENERAL.CONNECTION:") {
            let clean = val.trim();
            if !clean.is_empty() && clean != "--" {
                ssid = clean.to_string();
            }
        } else if ip.is_empty() && line.starts_with("IP4.ADDRESS") {
            if let Some((_, val)) = line.split_once(':') {
                let clean = val.trim();
                if !clean.is_empty() && clean != "--" {
                    ip = clean.to_string();
                }
            }
        }
    }
    (ssid, ip)
}

fn read_bar_network(
    state: &mut BarState,
    now_secs: f64,
    force_refresh: bool,
) -> (String, String, u64, String) {
    let Ok(entries) = fs::read_dir("/sys/class/net") else {
        return ("off".to_string(), "Sin conexión".to_string(), 0, String::new());
    };
    let mut ifaces: Vec<PathBuf> = entries.filter_map(Result::ok).map(|e| e.path()).collect();
    ifaces.sort();

    let mut active: Option<(PathBuf, String)> = None;
    for path in ifaces {
        let Some(name) = path.file_name().and_then(|n| n.to_str()).map(|s| s.to_string()) else {
            continue;
        };
        if name == "lo"
            || name.starts_with("veth")
            || name.starts_with("docker")
            || name.starts_with("br-")
            || name.starts_with("virbr")
        {
            continue;
        }
        let op = fs::read_to_string(path.join("operstate")).unwrap_or_default();
        if op.trim() == "up" {
            active = Some((path, name));
            break;
        }
    }

    let Some((iface_path, iname)) = active else {
        state.net_cache = None;
        return ("off".to_string(), "Sin conexión".to_string(), 0, String::new());
    };

    let is_wifi = iface_path.join("wireless").exists();
    let net_state = if is_wifi { "wifi" } else { "eth" }.to_string();
    let net_signal = if is_wifi {
        read_wireless_signal(&iname)
    } else {
        100
    };

    let cached = if !force_refresh {
        state.net_cache.as_ref().and_then(|(ci, cs, cip, ts)| {
            if ci == &iname && now_secs >= *ts && (now_secs - *ts) < 10.0 {
                Some((cs.clone(), cip.clone()))
            } else {
                None
            }
        })
    } else {
        None
    };

    let (ssid, ip) = if let Some(hit) = cached {
        hit
    } else {
        let (fetched_ssid, fetched_ip) = fetch_net_details(&iname);
        state.net_cache = Some((iname.clone(), fetched_ssid.clone(), fetched_ip.clone(), now_secs));
        (fetched_ssid, fetched_ip)
    };

    let net_name = if !ssid.is_empty() { ssid } else { iname };
    (net_state, net_name, net_signal, ip)
}

fn format_hours(hours: f64) -> String {
    if !hours.is_finite() || hours <= 0.0 {
        return String::new();
    }
    let total_mins = (hours * 60.0).round() as u64;
    if total_mins == 0 {
        return String::new();
    }
    let h = total_mins / 60;
    let m = total_mins % 60;
    if h > 0 {
        format!("{h}h {m:02}m")
    } else {
        format!("{m}m")
    }
}

fn read_battery() -> (bool, u64, String, f64, String) {
    let Ok(entries) = fs::read_dir("/sys/class/power_supply") else {
        return (false, 0, String::new(), 0.0, String::new());
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(Result::ok)
        .map(|e| e.path())
        .collect();
    dirs.sort();

    let mut ac_online = false;
    let mut bat_dir: Option<PathBuf> = None;

    for dir in dirs {
        let ptype = fs::read_to_string(dir.join("type")).unwrap_or_default();
        match ptype.trim() {
            "Mains" => {
                if fs::read_to_string(dir.join("online"))
                    .unwrap_or_default()
                    .trim()
                    == "1"
                {
                    ac_online = true;
                }
            }
            "Battery" => {
                if bat_dir.is_none() {
                    bat_dir = Some(dir);
                }
            }
            _ => {}
        }
    }

    let Some(dir) = bat_dir else {
        return (false, 0, String::new(), 0.0, String::new());
    };

    let pct = read_u64_file(&dir.join("capacity")).unwrap_or(0).min(100);
    let raw_status = fs::read_to_string(dir.join("status")).unwrap_or_default();
    let status = raw_status.trim();
    let bat_state = match status {
        "Charging" => "charging",
        "Full" | "Not charging" => {
            if ac_online {
                "plugged"
            } else {
                "discharging"
            }
        }
        _ => {
            if ac_online && pct >= 99 {
                "plugged"
            } else if ac_online {
                "charging"
            } else {
                "discharging"
            }
        }
    }
    .to_string();

    let power_now = read_u64_file(&dir.join("power_now"));
    let voltage_now = read_u64_file(&dir.join("voltage_now"));
    let current_now = read_u64_file(&dir.join("current_now"));
    let bat_watts = if let Some(p) = power_now {
        round1(p as f64 / 1_000_000.0)
    } else if let (Some(v), Some(c)) = (voltage_now, current_now) {
        round1((v as f64 * c as f64) / 1_000_000_000_000.0)
    } else {
        0.0
    };

    let bat_time = if let (Some(e_now), Some(p_now)) = (
        read_u64_file(&dir.join("energy_now")),
        power_now.filter(|&p| p > 0),
    ) {
        if bat_state == "discharging" {
            format_hours(e_now as f64 / p_now as f64)
        } else if bat_state == "charging" {
            if let Some(e_full) = read_u64_file(&dir.join("energy_full")).filter(|&f| f > e_now) {
                format_hours((e_full - e_now) as f64 / p_now as f64)
            } else {
                String::new()
            }
        } else {
            String::new()
        }
    } else if let (Some(c_now), Some(i_now)) = (
        read_u64_file(&dir.join("charge_now")),
        current_now.filter(|&i| i > 0),
    ) {
        if bat_state == "discharging" {
            format_hours(c_now as f64 / i_now as f64)
        } else if bat_state == "charging" {
            if let Some(c_full) = read_u64_file(&dir.join("charge_full")).filter(|&f| f > c_now) {
                format_hours((c_full - c_now) as f64 / i_now as f64)
            } else {
                String::new()
            }
        } else {
            String::new()
        }
    } else {
        String::new()
    };

    (true, pct, bat_state, bat_watts, bat_time)
}

pub fn run_bar(args: &[String]) {
    let force_refresh = args.iter().any(|a| a == "--refresh");
    let state_path = runtime_dir().join("qs-bar-state.json");
    let mut state: BarState = fs::read_to_string(&state_path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();

    let now_secs = read_uptime_secs().unwrap_or_else(unix_secs);
    let (has_bright, bright_pct) = read_backlight();
    let (net_state, net_name, net_signal, net_ip) =
        read_bar_network(&mut state, now_secs, force_refresh);
    let (has_battery, bat_pct, bat_state, bat_watts, bat_time) = read_battery();

    if let Ok(encoded) = serde_json::to_string(&state) {
        let _ = fs::write(state_path, encoded);
    }

    let out = BarOut {
        has_bright,
        bright_pct,
        net_state,
        net_name,
        net_signal,
        net_ip,
        has_battery,
        bat_pct,
        bat_state,
        bat_watts,
        bat_time,
    };
    if let Ok(json) = serde_json::to_string(&out) {
        println!("{json}");
    }
}

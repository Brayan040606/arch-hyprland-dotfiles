use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const LOC_TTL_SECS: f64 = 1800.0; // 30 min
const WEATHER_TTL_SECS: f64 = 900.0; // 15 min
const MAX_RESP_BYTES: u64 = 512 * 1024;
const MAX_APS: usize = 20;
const MIN_APS_FOR_BEACONDB: usize = 2;
const USER_AGENT: &str = "qs-backend/0.1 (quickshell-weather)";

#[derive(Debug, Clone, PartialEq, Eq)]
struct WifiAp {
    bssid: String,
    signal_dbm: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct LocationCache {
    source: String,
    provider: String,
    lat: f64,
    lon: f64,
    city: String,
    wifi_key: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    accuracy: Option<f64>,
    ts: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct WeatherOut {
    ok: bool,
    temp: String,
    city: String,
    desc: String,
    feels: String,
    humidity: String,
    icon: String,
    source: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    provider: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    lat: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    lon: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    accuracy: Option<f64>,
    ts: f64,
}

struct GeoResult {
    source: &'static str,
    provider: &'static str,
    lat: f64,
    lon: f64,
    accuracy: Option<f64>,
    fallback_city: String,
}

fn cache_dir() -> PathBuf {
    let base = env::var("XDG_CACHE_HOME").ok().filter(|s| !s.is_empty());
    match base {
        Some(xdg) => PathBuf::from(xdg),
        None => {
            let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
            PathBuf::from(home).join(".cache")
        }
    }
}

fn loc_cache_path() -> PathBuf {
    cache_dir().join("qs-weather-loc.json")
}

fn weather_cache_path() -> PathBuf {
    cache_dir().join("qs-weather.json")
}

fn unix_secs() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn read_json_file<T: for<'de> Deserialize<'de>>(path: &Path) -> Option<T> {
    let raw = fs::read_to_string(path).ok()?;
    serde_json::from_str(&raw).ok()
}

fn write_json_secure<T: Serialize>(path: &Path, val: &T) {
    let Some(parent) = path.parent() else {
        return;
    };
    if fs::create_dir_all(parent).is_err() {
        return;
    }
    let Ok(mut raw) = serde_json::to_string(val) else {
        return;
    };
    raw.push('\n');

    let tmp_name = format!(
        ".{}.tmp",
        path.file_name().and_then(|n| n.to_str()).unwrap_or("weather")
    );
    let tmp_path = parent.join(tmp_name);
    let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp_path)
    else {
        return;
    };
    if f.write_all(raw.as_bytes()).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return;
    }
    drop(f);
    let perm = fs::Permissions::from_mode(0o600);
    let _ = fs::set_permissions(&tmp_path, perm.clone());
    if fs::rename(&tmp_path, path).is_ok() {
        let _ = fs::set_permissions(path, perm);
    } else {
        let _ = fs::remove_file(&tmp_path);
    }
}

fn make_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(5))
        .timeout_read(Duration::from_secs(6))
        .timeout_write(Duration::from_secs(5))
        .timeout(Duration::from_secs(8))
        .redirects(5)
        .user_agent(USER_AGENT)
        .build()
}

fn read_json_limited(resp: ureq::Response) -> Option<Value> {
    let mut buf = Vec::new();
    resp.into_reader().take(MAX_RESP_BYTES).read_to_end(&mut buf).ok()?;
    let text = String::from_utf8_lossy(&buf);
    serde_json::from_str(&text).ok()
}

fn split_nmcli_terse_line(line: &str) -> Vec<String> {
    let mut fields = Vec::new();
    let mut cur = String::new();
    let mut escaped = false;
    for ch in line.chars() {
        if escaped {
            cur.push(ch);
            escaped = false;
        } else if ch == '\\' {
            escaped = true;
        } else if ch == ':' {
            fields.push(std::mem::take(&mut cur));
        } else {
            cur.push(ch);
        }
    }
    if escaped {
        cur.push('\\');
    }
    fields.push(cur);
    fields
}

fn normalize_bssid(raw: &str) -> Option<String> {
    let s = raw.trim().to_ascii_lowercase();
    if s.len() != 17 {
        return None;
    }
    let parts: Vec<&str> = s.split(':').collect();
    if parts.len() != 6 {
        return None;
    }
    for p in &parts {
        if p.len() != 2 || !p.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
    }
    if s == "00:00:00:00:00:00" || s == "ff:ff:ff:ff:ff:ff" {
        return None;
    }
    Some(s)
}

fn pct_to_dbm(pct: i32) -> i32 {
    (pct / 2 - 100).clamp(-100, -20)
}

fn parse_wifi_scan(output: &str) -> (String, Vec<WifiAp>) {
    let mut best_by_bssid: HashMap<String, i32> = HashMap::new();
    let mut active_key = String::new();

    for line in output.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let fields = split_nmcli_terse_line(line);
        if fields.len() < 3 {
            continue;
        }
        let active = fields[0].trim();
        let signal_str = fields[1].trim();
        let Some(bssid) = normalize_bssid(&fields[2]) else {
            continue;
        };
        let ssid = if fields.len() > 3 {
            fields[3..].join(":").trim().to_string()
        } else {
            String::new()
        };

        if (active.eq_ignore_ascii_case("yes") || active.eq_ignore_ascii_case("sí"))
            && active_key.is_empty()
        {
            active_key = format!("{bssid}|{ssid}");
        }

        if let Ok(pct) = signal_str.parse::<i32>() {
            let dbm = pct_to_dbm(pct);
            best_by_bssid
                .entry(bssid)
                .and_modify(|prev| {
                    if dbm > *prev {
                        *prev = dbm;
                    }
                })
                .or_insert(dbm);
        }
    }

    let mut aps: Vec<WifiAp> = best_by_bssid
        .into_iter()
        .map(|(bssid, signal_dbm)| WifiAp { bssid, signal_dbm })
        .collect();
    aps.sort_by(|a, b| b.signal_dbm.cmp(&a.signal_dbm).then_with(|| a.bssid.cmp(&b.bssid)));
    aps.truncate(MAX_APS);

    (active_key, aps)
}

fn scan_wifi() -> (String, Vec<WifiAp>) {
    let Ok(out) = Command::new("nmcli")
        .env("LC_ALL", "C")
        .args(["-t", "-f", "ACTIVE,SIGNAL,BSSID,SSID", "dev", "wifi", "list"])
        .output()
    else {
        return (String::new(), Vec::new());
    };
    if !out.status.success() {
        return (String::new(), Vec::new());
    }
    let text = String::from_utf8_lossy(&out.stdout);
    parse_wifi_scan(&text)
}

fn valid_coords(lat: f64, lon: f64) -> bool {
    lat.is_finite() && lon.is_finite() && (-90.0..=90.0).contains(&lat) && (-180.0..=180.0).contains(&lon)
}

fn parse_lat_lon_str(raw: &str) -> Option<(f64, f64)> {
    let (lat_s, lon_s) = raw.split_once(',')?;
    let lat = lat_s.trim().parse::<f64>().ok()?;
    let lon = lon_s.trim().parse::<f64>().ok()?;
    valid_coords(lat, lon).then_some((lat, lon))
}

fn geolocate_beacondb(agent: &ureq::Agent, aps: &[WifiAp]) -> Option<GeoResult> {
    if aps.len() < MIN_APS_FOR_BEACONDB {
        return None;
    }
    let ap_values: Vec<Value> = aps
        .iter()
        .map(|ap| {
            json!({
                "macAddress": ap.bssid,
                "signalStrength": ap.signal_dbm,
            })
        })
        .collect();
    let payload = json!({
        "wifiAccessPoints": ap_values,
        "fallbacks": { "ipf": false },
    });

    let resp = agent
        .post("https://api.beacondb.net/v1/geolocate")
        .set("Content-Type", "application/json")
        .send_json(payload)
        .ok()?;
    let data = read_json_limited(resp)?;

    // Defensa extra: ignorar si BeaconDB devolvió un fallback por IP
    if data.get("fallback").and_then(Value::as_str).is_some() {
        return None;
    }
    let loc = data.get("location")?;
    let lat = loc.get("lat").and_then(Value::as_f64)?;
    let lon = loc.get("lng").and_then(Value::as_f64)?;
    if !valid_coords(lat, lon) {
        return None;
    }
    let accuracy = data.get("accuracy").and_then(Value::as_f64).filter(|v| v.is_finite());

    Some(GeoResult {
        source: "beacondb",
        provider: "beacondb",
        lat,
        lon,
        accuracy,
        fallback_city: String::new(),
    })
}

fn geolocate_ip(agent: &ureq::Agent) -> Option<GeoResult> {
    if let Ok(resp) = agent.get("https://ipwho.is/").call() {
        if let Some(data) = read_json_limited(resp) {
            if data.get("success").and_then(Value::as_bool) == Some(true) {
                if let (Some(lat), Some(lon)) = (
                    data.get("latitude").and_then(Value::as_f64),
                    data.get("longitude").and_then(Value::as_f64),
                ) {
                    if valid_coords(lat, lon) {
                        let city = data
                            .get("city")
                            .and_then(Value::as_str)
                            .or_else(|| data.get("region").and_then(Value::as_str))
                            .unwrap_or("")
                            .to_string();
                        return Some(GeoResult {
                            source: "ip",
                            provider: "ipwho.is",
                            lat,
                            lon,
                            accuracy: None,
                            fallback_city: city,
                        });
                    }
                }
            }
        }
    }

    if let Ok(resp) = agent.get("https://ipinfo.io/json").call() {
        if let Some(data) = read_json_limited(resp) {
            if let Some(loc) = data.get("loc").and_then(Value::as_str) {
                if let Some((lat, lon)) = parse_lat_lon_str(loc) {
                    let city = data
                        .get("city")
                        .and_then(Value::as_str)
                        .or_else(|| data.get("region").and_then(Value::as_str))
                        .unwrap_or("")
                        .to_string();
                    return Some(GeoResult {
                        source: "ip",
                        provider: "ipinfo.io",
                        lat,
                        lon,
                        accuracy: None,
                        fallback_city: city,
                    });
                }
            }
        }
    }

    None
}

fn clean_label(raw: &str) -> String {
    let mut no_parens = String::with_capacity(raw.len());
    let mut depth = 0usize;
    for ch in raw.chars() {
        match ch {
            '(' => depth += 1,
            ')' => depth = depth.saturating_sub(1),
            _ if depth == 0 => no_parens.push(ch),
            _ => {}
        }
    }
    let collapsed = no_parens.split_whitespace().collect::<Vec<&str>>().join(" ");
    let trimmed = if let Some(rest) = collapsed.strip_prefix("Municipio de ") {
        rest.trim()
    } else if let Some(rest) = collapsed.strip_prefix("municipio de ") {
        rest.trim()
    } else {
        collapsed.as_str()
    };

    if trimmed.chars().count() > 40 {
        let clipped: String = trimmed.chars().take(39).collect();
        format!("{}…", clipped.trim_end())
    } else {
        trimmed.to_string()
    }
}

fn reverse_geocode(agent: &ureq::Agent, lat: f64, lon: f64, fallback_city: &str) -> String {
    let url = format!(
        "https://api.bigdatacloud.net/data/reverse-geocode-client?latitude={lat:.5}&longitude={lon:.5}&localityLanguage=es"
    );
    if let Ok(resp) = agent.get(&url).call() {
        if let Some(data) = read_json_limited(resp) {
            for key in ["locality", "city", "principalSubdivision"] {
                if let Some(val) = data.get(key).and_then(Value::as_str) {
                    let cleaned = clean_label(val);
                    if !cleaned.is_empty() {
                        return cleaned;
                    }
                }
            }
        }
    }
    let fb = clean_label(fallback_city);
    if !fb.is_empty() {
        fb
    } else {
        "Ubicación".to_string()
    }
}

fn round_temp_str(v: Option<&Value>) -> String {
    match v.and_then(Value::as_f64).filter(|n| n.is_finite()) {
        Some(n) => {
            let r = n.round() as i64;
            format!("{r}")
        }
        None => "--".to_string(),
    }
}

fn wmo_to_es(code: i64, is_day: bool) -> (&'static str, &'static str) {
    match code {
        0 => ("Despejado", if is_day { "󰖙" } else { "󰖔" }),
        1 => (
            if is_day { "Mayormente desp." } else { "Despejado" },
            if is_day { "󰖙" } else { "󰖔" },
        ),
        2 => ("Parc. nublado", if is_day { "󰖕" } else { "󰖐" }),
        3 => ("Nublado", "󰖐"),
        45 | 48 => ("Niebla", "󰖑"),
        51 => ("Llovizna ligera", "󰖗"),
        53 => ("Llovizna", "󰖗"),
        55 => ("Llovizna intensa", "󰖗"),
        56 | 57 => ("Llovizna helada", "󰖘"),
        61 => ("Lluvia ligera", "󰖗"),
        63 => ("Lluvia moderada", "󰖖"),
        65 => ("Lluvia intensa", "󰖖"),
        66 | 67 => ("Lluvia helada", "󰖘"),
        71 => ("Nevada ligera", "󰖘"),
        73 => ("Nevada", "󰖘"),
        75 => ("Nevada intensa", "󰖘"),
        77 => ("Granizo fino", "󰖘"),
        80 => ("Chubascos ligeros", "󰖗"),
        81 => ("Chubascos", "󰖖"),
        82 => ("Chubascos intensos", "󰖖"),
        85 | 86 => ("Chubascos de nieve", "󰖘"),
        95 => ("Tormenta", "󰖓"),
        96 | 99 => ("Tormenta c/granizo", "󰖓"),
        _ => ("Variable", "󰖐"),
    }
}

fn fetch_weather(agent: &ureq::Agent, loc: &LocationCache, now: f64) -> Option<WeatherOut> {
    let url = format!(
        "https://api.open-meteo.com/v1/forecast?latitude={:.5}&longitude={:.5}&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code&timezone=auto",
        loc.lat, loc.lon
    );
    let resp = agent.get(&url).call().ok()?;
    let data = read_json_limited(resp)?;
    let cur = data.get("current")?;

    let code = cur.get("weather_code").and_then(Value::as_i64).unwrap_or(-1);
    let is_day = cur.get("is_day").and_then(Value::as_i64).unwrap_or(1) != 0;
    let (desc, icon) = wmo_to_es(code, is_day);

    Some(WeatherOut {
        ok: true,
        temp: round_temp_str(cur.get("temperature_2m")),
        city: loc.city.clone(),
        desc: desc.to_string(),
        feels: round_temp_str(cur.get("apparent_temperature")),
        humidity: round_temp_str(cur.get("relative_humidity_2m")),
        icon: icon.to_string(),
        source: loc.source.clone(),
        provider: Some(loc.provider.clone()),
        lat: Some(loc.lat),
        lon: Some(loc.lon),
        accuracy: loc.accuracy,
        ts: now,
    })
}

fn emit(out: &WeatherOut) {
    let s = serde_json::to_string(out).unwrap_or_else(|_| {
        "{\"ok\":false,\"temp\":\"--\",\"city\":\"Clima\",\"desc\":\"No disponible\",\"feels\":\"--\",\"humidity\":\"--\",\"icon\":\"󰖐\",\"source\":\"none\",\"ts\":0}".to_string()
    });
    let mut stdout = io::stdout().lock();
    let _ = writeln!(stdout, "{s}");
    let _ = stdout.flush();
}

pub fn run(args: &[String]) {
    let force_refresh = args.iter().any(|a| a == "--refresh" || a == "-r");
    let now = unix_secs();

    let (wifi_key, aps) = scan_wifi();
    let cached_loc: Option<LocationCache> = read_json_file(&loc_cache_path());
    let cached_weather: Option<WeatherOut> =
        read_json_file::<WeatherOut>(&weather_cache_path()).filter(|w| w.ok && w.ts > 0.0);

    let loc_fresh = cached_loc.as_ref().is_some_and(|l| {
        !force_refresh
            && (now - l.ts) >= 0.0
            && (now - l.ts) < LOC_TTL_SECS
            && l.wifi_key == wifi_key
    });

    let agent = make_agent();
    let mut loc_changed = false;

    let active_loc: Option<LocationCache> = if loc_fresh {
        cached_loc.clone()
    } else {
        let geo = geolocate_beacondb(&agent, &aps).or_else(|| geolocate_ip(&agent));
        if let Some(g) = geo {
            let city = reverse_geocode(&agent, g.lat, g.lon, &g.fallback_city);
            if let Some(prev) = &cached_loc {
                if (prev.lat - g.lat).abs() > 0.01
                    || (prev.lon - g.lon).abs() > 0.01
                    || prev.city != city
                    || prev.source != g.source
                {
                    loc_changed = true;
                }
            } else {
                loc_changed = true;
            }
            let updated = LocationCache {
                source: g.source.to_string(),
                provider: g.provider.to_string(),
                lat: g.lat,
                lon: g.lon,
                city,
                wifi_key,
                accuracy: g.accuracy,
                ts: now,
            };
            write_json_secure(&loc_cache_path(), &updated);
            Some(updated)
        } else {
            cached_loc.clone()
        }
    };

    let weather_fresh = cached_weather.as_ref().is_some_and(|w| {
        !force_refresh
            && !loc_changed
            && (now - w.ts) >= 0.0
            && (now - w.ts) < WEATHER_TTL_SECS
    });

    if weather_fresh {
        if let Some(w) = cached_weather {
            emit(&w);
            return;
        }
    }

    if let Some(loc) = active_loc.as_ref() {
        if let Some(w) = fetch_weather(&agent, loc, now) {
            write_json_secure(&weather_cache_path(), &w);
            emit(&w);
            return;
        }
    }

    if let Some(w) = cached_weather {
        emit(&w);
        return;
    }

    let (city, desc, source, lat, lon, provider) = match active_loc {
        Some(l) => (
            l.city,
            "Sin conexión".to_string(),
            l.source,
            Some(l.lat),
            Some(l.lon),
            Some(l.provider),
        ),
        None => (
            "Sin red".to_string(),
            "No disponible".to_string(),
            "none".to_string(),
            None,
            None,
            None,
        ),
    };

    emit(&WeatherOut {
        ok: false,
        temp: "--".to_string(),
        city,
        desc,
        feels: "--".to_string(),
        humidity: "--".to_string(),
        icon: "󰖐".to_string(),
        source,
        provider,
        lat,
        lon,
        accuracy: None,
        ts: now,
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_nmcli_terse_escaped_colons() {
        let sample = "\
no:95:7A\\:3E\\:A1\\:C5\\:E7\\:99:
yes:89:78\\:3E\\:A1\\:E5\\:E7\\:9D:Mi\\:Red:Casa
no:40:78\\:3E\\:A1\\:E5\\:E7\\:9D:Dup
no:50:00\\:00\\:00\\:00\\:00\\:00:Invalid
no:60:48\\:4C\\:29\\:FA\\:06\\:C8:Totalplay
";
        let (key, aps) = parse_wifi_scan(sample);
        assert_eq!(key, "78:3e:a1:e5:e7:9d|Mi:Red:Casa");
        assert_eq!(aps.len(), 3);
        assert_eq!(aps[0].bssid, "7a:3e:a1:c5:e7:99");
        assert_eq!(aps[0].signal_dbm, pct_to_dbm(95));
        assert_eq!(aps[1].bssid, "78:3e:a1:e5:e7:9d");
        assert_eq!(aps[1].signal_dbm, pct_to_dbm(89));
        assert_eq!(aps[2].bssid, "48:4c:29:fa:06:c8");
    }

    #[test]
    fn cleans_location_labels() {
        assert_eq!(
            clean_label("El Treinta Y Nueve (Dos Jagueeyes)"),
            "El Treinta Y Nueve"
        );
        assert_eq!(
            clean_label("Municipio de Ixtapaluca"),
            "Ixtapaluca"
        );
        assert_eq!(
            clean_label("Chalco de Díaz Covarrubias"),
            "Chalco de Díaz Covarrubias"
        );
    }

    #[test]
    fn parses_ipinfo_loc() {
        assert_eq!(
            parse_lat_lon_str("19.2611,-98.8964"),
            Some((19.2611, -98.8964))
        );
        assert_eq!(parse_lat_lon_str("99.0,-98.0"), None);
    }

    #[test]
    fn maps_wmo_day_and_night() {
        assert_eq!(wmo_to_es(0, true), ("Despejado", "󰖙"));
        assert_eq!(wmo_to_es(0, false), ("Despejado", "󰖔"));
        assert_eq!(wmo_to_es(95, true), ("Tormenta", "󰖓"));
    }
}

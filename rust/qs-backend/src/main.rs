mod ai_chat;
mod ollama_hw;
mod sysinfo;
mod weather;

use std::env;

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("Uso: qs-backend <sysinfo|metrics|bar|weather|ollama-hw|ai-chat> [args...]");
        std::process::exit(1);
    }

    match args[0].as_str() {
        "sysinfo" => sysinfo::run_sysinfo(),
        "metrics" => sysinfo::run_metrics(),
        "bar" => sysinfo::run_bar(&args[1..]),
        "weather" => weather::run(&args[1..]),
        "ollama-hw" => ollama_hw::run(),
        "ai-chat" => ai_chat::run(&args[1..]),
        other => {
            eprintln!("Subcomando desconocido: {other}");
            std::process::exit(1);
        }
    }
}

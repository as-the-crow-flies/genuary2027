//! `cargo run -r -- [day] [--seed N] [--record [seconds]] [--blur N]`
//!
//!   cargo run -r                    the newest day
//!   cargo run -r -- 7               days/07.wgsl
//!   cargo run -r -- 7 --record      out/07.mp4: one loop
//!   cargo run -r -- 7 --record 15 --blur 8

use genuary::{days, Options, Record};

fn main() {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info")).init();

    let mut day = days().last().expect("no days").to_string();
    let mut options = Options::default();
    let mut args = std::env::args().skip(1).peekable();
    while let Some(arg) = args.next() {
        let mut number = |name| args.next().and_then(|s| s.parse().ok()).unwrap_or_else(|| panic!("{name} needs a number"));
        match arg.as_str() {
            "--seed" => options.seed = number("--seed"),
            "--blur" => options.record.get_or_insert(Record::default()).blur = number("--blur"),
            "--record" => {
                let seconds = args.next_if(|s| s.parse::<f32>().is_ok()).and_then(|s| s.parse().ok());
                options.record.get_or_insert(Record::default()).seconds = seconds;
            }
            // `7` is `07`.
            other => day = format!("{other:0>2}"),
        }
    }

    if !days().any(|name| name == day) {
        eprintln!("no day {day}; there are: {}", days().collect::<Vec<_>>().join(", "));
        std::process::exit(1);
    }
    genuary::run(&day, options);
}

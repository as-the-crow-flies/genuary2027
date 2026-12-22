//! `cargo run -r -- [sketch] [--seed N] [--record [seconds]] [--blur N]`
//!
//!   cargo run -r                    the newest day
//!   cargo run -r -- 7               day 7 (`days/07`)
//!   cargo run -r -- 7 --record      out/07.mp4: one loop, or `Config::seconds`
//!   cargo run -r -- 7 --record 15 --blur 8

use genuary::{Options, SKETCHES};

fn main() {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info")).init();

    let mut name = SKETCHES.last().unwrap().to_string();
    let mut options = Options::default();
    let mut args = std::env::args().skip(1).peekable();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--seed" => options.seed = args.next().and_then(|s| s.parse().ok()).expect("--seed needs a number"),
            "--record" => {
                let seconds = args.next_if(|s| s.parse::<f32>().is_ok()).map(|s| s.parse().unwrap());
                options.record = Some(genuary::Record { seconds, blur: 1 });
            }
            "--blur" => {
                let blur = args.next().and_then(|s| s.parse().ok()).expect("--blur needs a number");
                options.record.get_or_insert(genuary::Record { seconds: None, blur }).blur = blur;
            }
            // `7` is `07`.
            day if day.parse::<u32>().is_ok() => name = format!("{:02}", day.parse::<u32>().unwrap()),
            other => name = other.to_string(),
        }
    }

    if !genuary::start(&name, options) {
        eprintln!("no sketch {name:?}; there are: {}", SKETCHES.join(", "));
        std::process::exit(1);
    }
}

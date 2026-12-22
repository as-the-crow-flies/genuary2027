//! Natively: plays samples on the default output, through `cpal`. `src/web/speaker.js` does the
//! same in a browser.

use std::sync::{Arc, Mutex};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};

use crate::sound::RATE;

/// Off until `toggle`.
#[derive(Default)]
pub struct Speaker {
    stream: Option<cpal::Stream>,
    tape: Arc<Mutex<Tape>>,
}

impl Speaker {
    pub fn toggle(&mut self) {
        if self.stream.take().is_none() {
            *self.tape.lock().unwrap() = Tape::default();
            match open(self.tape.clone()) {
                Ok(stream) => self.stream = Some(stream),
                Err(error) => log::error!("no sound: {error}"),
            }
        }
    }

    pub fn on(&self) -> bool {
        self.stream.is_some()
    }

    /// The number of the next sample the output asks for.
    pub fn now(&self) -> f64 {
        self.tape.lock().unwrap().at
    }

    /// How many samples it takes from there to your ears.
    pub fn delay(&self) -> f64 {
        self.tape.lock().unwrap().delay
    }

    /// What plays samples from number `at` on.
    pub fn player(&self) -> impl FnOnce(f64, &[f32]) + use<> {
        let tape = self.tape.clone();
        move |at, samples| tape.lock().unwrap().write(at as i64, samples)
    }
}

fn open(tape: Arc<Mutex<Tape>>) -> Result<cpal::Stream, cpal::Error> {
    let device = cpal::default_host()
        .default_output_device()
        .ok_or_else(|| cpal::Error::new(cpal::ErrorKind::DeviceNotAvailable))?;
    let config: cpal::StreamConfig = device.default_output_config()?.into();
    let channels = config.channels as usize;
    let step = RATE as f64 / config.sample_rate as f64;
    let stream = device.build_output_stream(
        config,
        move |out: &mut [f32], info: &cpal::OutputCallbackInfo| {
            let mut tape = tape.lock().unwrap();
            let times = info.timestamp();
            tape.delay = times.playback.duration_since(times.callback).as_secs_f64() * RATE as f64;
            for frame in out.chunks_mut(channels) {
                let [left, right] = tape.read(step);
                if let [mono] = frame {
                    *mono = 0.5 * (left + right);
                } else {
                    frame.fill(0.0);
                    frame[..2].copy_from_slice(&[left, right]);
                }
            }
        },
        |error| log::warn!("sound: {error}"),
        None,
    )?;
    stream.play()?;
    Ok(stream)
}

/// The last and next second or so of samples, by number.
struct Tape {
    samples: Vec<[f32; 2]>,
    /// Which sample is where in `samples`; what is not there in time is a gap.
    numbers: Vec<i64>,
    at: f64,
    delay: f64,
    /// Fades gaps out and in: a jump is a click.
    gain: f32,
    last: [f32; 2],
}

impl Default for Tape {
    fn default() -> Self {
        Self {
            samples: vec![[0.0; 2]; Self::LENGTH],
            numbers: vec![-1; Self::LENGTH],
            at: 0.0,
            delay: 0.0,
            gain: 0.0,
            last: [0.0; 2],
        }
    }
}

impl Tape {
    const LENGTH: usize = 65_536;

    fn write(&mut self, at: i64, samples: &[f32]) {
        for (number, sample) in (at..).zip(samples.chunks_exact(2)) {
            let i = number as usize % Self::LENGTH;
            self.samples[i] = [sample[0], sample[1]];
            self.numbers[i] = number;
        }
    }

    /// The next sample, `step` on from the last: 1 when the output has our rate.
    fn read(&mut self, step: f64) -> [f32; 2] {
        let number = self.at as i64;
        let part = self.at.fract() as f32;
        self.at += step;
        let [i, j] = [number, number + 1].map(|n| n as usize % Self::LENGTH);
        let here = self.numbers[i] == number && (part == 0.0 || self.numbers[j] == number + 1);
        if here {
            let (a, b) = (self.samples[i], self.samples[j]);
            self.last = [0, 1].map(|c| if part == 0.0 { a[c] } else { a[c] + part * (b[c] - a[c]) });
        }
        self.gain = (self.gain + if here { 1.0 } else { -1.0 } / 480.0).clamp(0.0, 1.0);
        self.last.map(|x| x * self.gain)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plays_samples_in_order_whatever_the_blocks() {
        let mut tape = Tape::default();
        let all: Vec<f32> = (0..2000).map(|i| (i / 2) as f32).collect();
        tape.write(300, &all[600..]);
        tape.write(0, &all[..600]);
        for n in 0..1000 {
            let [left, right] = tape.read(1.0);
            assert_eq!(left, right);
            if n >= 480 {
                assert_eq!(left, n as f32);
            }
        }
    }

    #[test]
    fn a_gap_makes_no_jump() {
        let mut tape = Tape::default();
        tape.write(0, &[1.0; 2000]);
        tape.write(3000, &[1.0; 4000]);
        let mut before = 0.0;
        let mut least = 1.0f32;
        for n in 0..5000 {
            let [x, _] = tape.read(1.0);
            assert!((x - before).abs() < 0.01, "a jump at {n}");
            before = x;
            if n > 1500 {
                least = least.min(x);
            }
        }
        assert_eq!((least, before), (0.0, 1.0));
    }

    /// Opens the real output, and plays silence. `cargo test -- --ignored`
    #[test]
    #[ignore]
    fn the_output_opens_and_runs() {
        let mut speaker = Speaker::default();
        speaker.toggle();
        assert!(speaker.on());
        std::thread::sleep(std::time::Duration::from_millis(1500));
        let (now, delay) = (speaker.now(), speaker.delay());
        println!("played {now} samples in 1.5 s, {} ms to your ears", 1000.0 * delay / RATE as f64);
        assert!(now > 0.5 * RATE as f64 && now < 1.8 * RATE as f64);
    }
}

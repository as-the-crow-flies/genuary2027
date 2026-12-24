//! Time for the live view: every display refresh is a frame, and moves the day on by
//! the real time since the last one (`dt`), whatever the display's rate. A recording
//! doesn't use this: it steps exactly `1 / FPS` per frame.

use web_time::Instant;

use crate::finish::letterbox;
use crate::gpu::SIZE;
use crate::sound::{Listen, MAX, RATE};

pub struct Clock {
    last: Option<Instant>,
    /// Make no frames, except one per `step`.
    pub paused: bool,
    /// Make one frame while paused (`.`).
    pub step: bool,
    /// The `dt` of a step while paused.
    period: f32,
}

/// The longest `dt`: after a stall (a hidden tab, a breakpoint), carry on instead of jumping.
const MAX_DT: f32 = 0.1;

impl Clock {
    pub fn new(fps: f32) -> Self {
        Self {
            last: None,
            paused: false,
            step: false,
            period: 1.0 / fps,
        }
    }

    /// Call on every display refresh: the seconds to move on by, or `None` while paused.
    pub fn tick(&mut self) -> Option<f32> {
        let now = Instant::now();
        let dt = self
            .last
            .map_or(self.period, |last| (now - last).as_secs_f32().min(MAX_DT));
        self.last = Some(now);
        if self.paused {
            return std::mem::take(&mut self.step).then_some(self.period);
        }
        Some(dt)
    }

    /// Seconds since the last `tick`: the next one gives this or more.
    pub fn waited(&self) -> f32 {
        self.last.map_or(0.0, |last| last.elapsed().as_secs_f32().min(MAX_DT))
    }
}

/// How much sound is made ahead, in seconds. A click is heard this much later (and what the
/// output adds); when the GPU stalls for longer, the sound has a gap.
const AHEAD: f64 = 0.08;

/// How much of `dt` the picture may gain or lose to stay with the sound: too little to see.
const DRIFT: f32 = 0.2;

/// One time for the picture and the sound. The picture is `AHEAD` of what is heard, and the
/// sound is made up to where the picture is, but never beyond: what the next picture adds to the
/// scene can then still be heard from its start.
///
/// Samples have two numbers: the speaker's, and the day's, which is its time.
#[derive(Clone, Copy)]
pub struct Together {
    /// The speaker's number of the next sample to make.
    pub next: f64,
    /// From the speaker's numbers to the day's.
    since: f64,
}

impl Together {
    /// The speaker is at `now`, and the picture at `time`.
    pub fn start(now: f64, time: f32) -> Self {
        let rate = RATE as f64;
        let next = now + (AHEAD * rate).round();
        Self { next, since: (time as f64 * rate).round() - next }
    }

    /// The samples to make now, maybe none. The last picture was at `time`, `waited` seconds ago.
    pub fn block(&mut self, now: f64, time: f32, waited: f32) -> Listen {
        let rate = RATE as f64;
        // The next picture is here or later.
        let picture = (time as f64 + ((1.0 - DRIFT) * waited) as f64) * rate - self.since;
        let end = (now + AHEAD * rate).min(picture).floor();
        let count = (end - self.next).clamp(0.0, MAX as f64);
        let block = Listen::new((self.next + self.since) as u32, count as u32, time);
        self.next += count;
        block
    }

    /// `dt`, a little more or less, so that the picture gets to `AHEAD` and stays there.
    pub fn drift(&self, now: f64, time: f32, dt: f32) -> f32 {
        let there = (now + self.since) / RATE as f64 + AHEAD;
        let off = (there - time as f64 - dt as f64) as f32;
        dt + (0.05 * off).clamp(-DRIFT * dt, DRIFT * dt)
    }
}

/// How many pixels to draw live. As many as the screen shows, up to `SIZE`; fewer when the
/// device can't keep up. Phones differ too much to guess.
pub struct Pace {
    /// Of all pixels, along a side.
    scale: f32,
    /// Between frames, and what the GPU needed for one, in seconds.
    times: Vec<f32>,
    works: Vec<f32>,
    /// The scale before trying for more than 60 fps.
    before: Option<f32>,
    tried: bool,
}

impl Pace {
    /// Slower than this (seconds) is too slow: 60 fps, with some room.
    const SLOW: f32 = 1.0 / 50.0;
    /// What fast screens (120 Hz) can do, but only for a slightly smaller picture.
    const FAST: f32 = 1.0 / 100.0;
    const FRAMES: usize = 20;
    const LEAST: f32 = 0.3;
    const LEAST_FAST: f32 = 0.7;
    /// How much of a refresh the GPU may work: the rest is for the browser.
    const PART: f32 = 0.65;

    pub fn new() -> Self {
        Self { scale: 1.0, times: Vec::new(), works: Vec::new(), before: None, tried: false }
    }

    /// A frame came `dt` after the last, for which the GPU worked `work`. Only `dt` says whether it is
    /// too slow, but it is a whole number of refreshes: how much too slow is in `work`.
    pub fn frame(&mut self, dt: f32, work: f32) {
        self.times.push(dt);
        self.works.push(work);
        if self.times.len() < Self::FRAMES {
            return;
        }
        // The median: a hiccup doesn't count.
        let [time, work] = [&mut self.times, &mut self.works].map(|list| {
            list.sort_by(f32::total_cmp);
            let median = list[Self::FRAMES / 2];
            list.clear();
            median
        });
        // The picture's side for `fps`. At least 1: the GPU isn't what is slow (low power mode).
        let fits = |fps: f32| (Self::PART / fps / work.max(1e-4)).sqrt();

        if let Some(scale) = self.before.take() {
            if time > Self::FAST {
                self.scale = scale; // it didn't help: a screen of 60 Hz
            }
        } else if time > Self::SLOW {
            self.scale = (self.scale * fits(60.0).clamp(0.5, 1.0)).max(Self::LEAST);
        } else if time > Self::FAST && !self.tried {
            self.tried = true;
            let scale = self.scale * fits(120.0).min(1.0);
            if scale >= Self::LEAST_FAST && scale < self.scale {
                self.before = Some(self.scale);
                self.scale = scale;
            }
        }
    }

    /// The artboard's size for a window.
    pub fn size(&self, window: [u32; 2]) -> [u32; 2] {
        let [_, _, width, _] = letterbox(window);
        let scale = (width / SIZE[0] as f32).min(1.0) * self.scale;
        SIZE.map(|side| ((side as f32 * scale).round() as u32).max(16))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Run on a device that takes `cost` seconds for all pixels, on a screen of `refresh`.
    /// The browser takes 2 ms itself.
    fn settle(cost: f32, refresh: f32) -> f32 {
        let mut pace = Pace::new();
        for _ in 0..1000 {
            let work = cost * pace.scale * pace.scale;
            pace.frame(((work + 0.002) / refresh).ceil() * refresh, work);
        }
        pace.scale
    }

    /// Pictures at uneven times, and a speaker that takes 512 samples at once: the sound has no
    /// gaps, and is never made beyond the next picture.
    #[test]
    fn sound_waits_for_the_picture() {
        for refresh in [1.0 / 120.0, 1.0 / 60.0, 1.0 / 30.0_f64] {
            let speaker = |clock: f64| (clock * RATE as f64 / 512.0).floor() * 512.0;
            let (mut clock, mut time) = (0.0, 5.0_f32);
            let mut together = Together::start(0.0, time);
            for i in 0..5000 {
                let dt = refresh * [0.7, 1.3, 1.0, 1.6, 0.4][i * i % 5];
                for part in [0.1, 0.6, 1.0] {
                    let now = speaker(clock + part * dt);
                    assert!(together.next >= now, "a gap at {clock}, {refresh}");
                    together.block(now, time, (part * dt) as f32);
                }
                clock += dt;
                time += together.drift(speaker(clock), time, dt as f32);
                let made = (together.next + together.since) / RATE as f64;
                assert!(made < time as f64 + 1e-4, "{made} is beyond {time}, {refresh}");
                assert!((time as f64 - clock - 5.0).abs() < 0.03, "{time} at {clock}, {refresh}");
            }
        }
    }

    #[test]
    fn fast_devices_draw_all_pixels() {
        assert_eq!(settle(0.010, 1.0 / 60.0), 1.0);
        assert_eq!(settle(0.006, 1.0 / 120.0), 1.0);
    }

    #[test]
    fn a_little_smaller_reaches_120_fps_but_not_much_smaller() {
        let scale = settle(0.010, 1.0 / 120.0);
        assert!((0.7..1.0).contains(&scale) && 0.010 * scale * scale <= 1.0 / 120.0, "{scale}");
        assert_eq!(settle(0.013, 1.0 / 120.0), 1.0);
    }

    #[test]
    fn slow_devices_draw_fewer_and_reach_60_fps() {
        for cost in [0.016, 0.02, 0.025, 0.03, 0.04, 0.05, 0.1] {
            let scale = settle(cost, 1.0 / 60.0);
            let sharpest = (0.0108 / cost).sqrt() - 0.01;
            assert!((sharpest..1.0).contains(&scale) && cost * scale * scale <= 1.0 / 60.0, "{cost}: {scale}");
        }
    }

    #[test]
    fn a_slow_screen_keeps_all_pixels() {
        assert_eq!(settle(0.010, 1.0 / 30.0), 1.0);
    }
}

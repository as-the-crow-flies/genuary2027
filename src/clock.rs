//! Time for the live view: every display refresh is a frame, and moves the day on by
//! the real time since the last one (`dt`), whatever the display's rate. A recording
//! doesn't use this: it steps exactly `1 / FPS` per frame.

use web_time::Instant;

use crate::finish::letterbox;
use crate::gpu::SIZE;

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
}

/// How many pixels to draw live. As many as the screen shows, up to `SIZE`; fewer when the
/// device can't keep up. Phones differ too much to guess.
pub struct Pace {
    /// Of all pixels, along a side.
    scale: f32,
    times: Vec<f32>,
    /// The scale and the time per frame before the last change.
    before: Option<(f32, f32)>,
    done: bool,
}

impl Pace {
    /// Slower than this (seconds) is too slow: 60 fps, with some room.
    const SLOW: f32 = 1.0 / 50.0;
    const FRAMES: usize = 20;
    const LEAST: f32 = 0.3;

    pub fn new() -> Self {
        Self { scale: 1.0, times: Vec::new(), before: None, done: false }
    }

    /// A frame took `dt`.
    pub fn frame(&mut self, dt: f32) {
        self.times.push(dt);
        if self.done || self.times.len() < Self::FRAMES {
            self.times.truncate(Self::FRAMES);
            return;
        }
        // The median: a hiccup doesn't count.
        self.times.sort_by(f32::total_cmp);
        let time = self.times[Self::FRAMES / 2];
        self.times.clear();
        if time < Self::SLOW {
            self.before = None;
            return;
        }
        match self.before {
            // Fewer pixels didn't help: the screen itself is slow (low power mode), so go back.
            Some((scale, last)) if last < 0.9 * MAX_DT && time > 0.9 * last => {
                self.scale = scale;
                self.done = true;
            }
            _ => {
                self.before = Some((self.scale, time));
                self.scale *= (Self::SLOW / time).sqrt().clamp(0.5, 0.85);
                if self.scale < Self::LEAST {
                    self.scale = Self::LEAST;
                    self.done = true;
                }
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
    fn settle(cost: f32, refresh: f32) -> f32 {
        let mut pace = Pace::new();
        for _ in 0..1000 {
            pace.frame((cost * pace.scale * pace.scale / refresh).ceil() * refresh);
        }
        pace.scale
    }

    #[test]
    fn fast_devices_draw_all_pixels() {
        assert_eq!(settle(0.010, 1.0 / 60.0), 1.0);
        assert_eq!(settle(0.010, 1.0 / 120.0), 1.0);
    }

    #[test]
    fn slow_devices_draw_fewer_and_reach_60_fps() {
        for cost in [0.025, 0.05, 0.1] {
            let scale = settle(cost, 1.0 / 60.0);
            assert!(scale < 1.0 && cost * scale * scale <= 1.0 / 60.0, "{cost}: {scale}");
        }
    }

    #[test]
    fn a_slow_screen_keeps_all_pixels() {
        assert_eq!(settle(0.010, 1.0 / 30.0), 1.0);
    }
}

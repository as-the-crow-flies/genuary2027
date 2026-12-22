//! Time for the live view: every display refresh is a frame, and moves the sketch on by
//! the real time since the last one (`dt`), whatever the display's rate. A recording
//! doesn't use this: it steps exactly `1 / Config::fps` per frame.

use web_time::Instant;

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

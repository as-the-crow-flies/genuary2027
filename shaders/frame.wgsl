// The frame: time, the pointer, the seed. `use frame;` declares it at @group(0) @binding(0);
// bind `ctx.frame_buffer` there. Must match `Frame` in src/lib.rs.

struct Frame {
    size: vec2f,     // the artboard, in pixels
    pointer: vec2f,  // mouse or finger, in artboard pixels from the top left; negative: none
    time: f32,       // seconds since the start; stands still while paused
    dt: f32,         // seconds since the last frame: real time live, 1 / fps in a recording
    phase: f32,      // 0 to 1 over the loop; 0 without one
    index: u32,      // frames since the start
    seed: u32,       // `N` picks a new one; `?seed=` on the web
    down: u32,       // 1 while the mouse button or a finger is down
    fps: f32,        // of a recording
    duration: f32,   // seconds of the loop; 0 without one
}

@group(0) @binding(0) var<uniform> frame: Frame;

// A pixel position as centred coordinates: y up, the short side from -1 to 1.
fn centred(position: vec2f) -> vec2f {
    let p = (2.0 * position - frame.size) / min(frame.size.x, frame.size.y);
    return vec2f(p.x, -p.y);
}

// The pointer in centred coordinates, and whether there is one.
fn pointer() -> vec2f {
    return centred(frame.pointer);
}

fn has_pointer() -> bool {
    return frame.pointer.x >= 0.0;
}

// An angle that goes round once per loop: sin(loop_angle()) loops seamlessly.
fn loop_angle() -> f32 {
    return 6.28318530718 * frame.phase;
}

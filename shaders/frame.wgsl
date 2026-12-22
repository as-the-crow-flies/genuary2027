// What changes every frame. Must match `Frame` in src/scene.rs.
struct Frame {
    size: vec2f,     // the artboard, in pixels: 1080, or fewer live
    pointer: vec2f,  // mouse or finger, in pixels from the top left; negative: none
    time: f32,       // seconds
    seed: u32,       // `N` picks a new one; `?seed=` on the web
    down: u32,       // 1 while the mouse button or a finger is down
}

@group(0) @binding(0) var<uniform> frame: Frame;

// Pixels to centred coordinates: y up, the short side from -1 to 1.
fn centred(position: vec2f) -> vec2f {
    return vec2f(1.0, -1.0) * (2.0 * position - frame.size) / min(frame.size.x, frame.size.y);
}

// 0 to 1 over the day's LOOP, and as an angle: whole multiples of it loop seamlessly.
fn phase() -> f32 {
    return fract(frame.time / LOOP);
}

fn turn() -> f32 {
    return 6.28318530718 * phase();
}

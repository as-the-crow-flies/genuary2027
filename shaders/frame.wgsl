// What changes every frame. Must match `Frame` in src/scene.rs.
struct Frame {
    size: vec2f,     // the artboard, in pixels: 1080, or fewer live
    pointer: vec2f,  // mouse or finger, in pixels from the top left; negative: none
    time: f32,       // seconds
    seed: u32,       // `N` picks a new one; `?seed=` on the web
    down: u32,       // 1 while the mouse button or a finger is down
    clicks: u32,     // how often it went down
    dt: f32,         // seconds since the last picture, for `update_scene`
}

// Global, so it can be read everywhere.
@group(0) @binding(0) var<uniform> FRAME: Frame;

// How long ago that was, in seconds; negative if it is still to come. The same in a picture and in a
// sound, so both can follow what is in the state.
fn since(time: f32) -> f32 {
    return FRAME.time - time + ahead;
}

var<private> ahead: f32; // for the kit: from FRAME.time to the sample a sound is at; 0 in a picture

// Pixels to centred coordinates: y up, the short side from -1 to 1.
fn centred(position: vec2f) -> vec2f {
    return vec2f(1.0, -1.0) * (2.0 * position - FRAME.size) / min(FRAME.size.x, FRAME.size.y);
}

// 0 to 1 over the day's LOOP, and as an angle: whole multiples of it loop seamlessly.
fn phase(time: f32) -> f32 {
    return fract(time / LOOP);
}

fn turn(time: f32) -> f32 {
    return 6.28318530718 * phase(time);
}

// For random numbers from the time: `random(time_seed(FRAME.time))`, or `random2` and so on. Another one every
// millisecond, and the same in every loop.
fn time_seed(time: f32) -> u32 {
    return u32(round(1000.0 * LOOP * phase(time))) % u32(round(1000.0 * LOOP));
}

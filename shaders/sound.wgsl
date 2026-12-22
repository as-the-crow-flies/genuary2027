// Sound, made on the GPU a little ahead of what you hear. In a day: `use sound;` and define
//
//   struct SoundState    what to remember from sample to sample; it starts as zeros
//
//   fn update_sound(state: SoundState, scene: SceneState, frame: Frame, picture: texture_2d<f32>) -> SoundState
//                        the next state, before every sample; `picture` is the last one: see `colour_at`
//   fn sound(t: f32, state: SoundState) -> vec2f
//                        where the left and right speaker are, -1 to 1. t is in seconds, from 0 to
//                        LOOP and then from 0 again

const RATE = 48000.0; // samples per second

fn sine(turns: f32) -> f32 {
    return sin(6.28318530718 * fract(turns));
}

// ---- The pass ----

struct Listen {
    start: u32, // the number of the first sample
    count: u32,
}

@group(0) @binding(3) var<uniform> listen: Listen;
@group(0) @binding(4) var<storage, read_write> kept: SoundState;
@group(0) @binding(5) var<storage, read_write> samples: array<vec2f>;

@compute @workgroup_size(1)
fn sound_pass() {
    _ = &state_now; // bound, also when the day doesn't look at them
    _ = frame_now.time;
    _ = painted;
    let scene = state_now;
    let frame = frame_now;
    var state: SoundState;
    if (listen.start > 0u) { state = kept; }
    for (var i = 0u; i < listen.count; i++) {
        let t = f32((listen.start + i) % u32(LOOP * RATE)) / RATE;
        state = update_sound(state, scene, frame, painted);
        samples[i] = tanh(sound(t, state)); // too loud gets squeezed, not cut off
    }
    kept = state;
}

// Sound, made on the GPU a little before you hear it. In a day: `use sound;` and define
//
//   fn sound(t: f32) -> vec2f    where the left and right speaker are, -1 to 1
//
// t is in seconds, from 0 to LOOP and then from 0 again. For how long ago something in SCENE_STATE
// was: `since(time)`, not FRAME.time, which is only the time of the last picture.

const RATE = 48000.0; // samples per second

fn sine(turns: f32) -> f32 {
    return sin(6.28318530718 * fract(turns));
}

// ---- The pass ----

struct Listen {
    start: u32, // the number of the first sample, since the day began
    count: u32,
    ahead: f32, // from FRAME.time to the first sample, in seconds
}

@group(0) @binding(2) var<uniform> listen: Listen;
@group(0) @binding(3) var<storage, read_write> samples: array<vec2f>;

@compute @workgroup_size(1)
fn sound_pass() {
    _ = &SCENE_STATE; // bound, also when the day doesn't look at them
    _ = FRAME.time;
    for (var i = 0u; i < listen.count; i++) {
        ahead = listen.ahead + f32(i) / RATE;
        let t = f32((listen.start + i) % u32(LOOP * RATE)) / RATE;
        samples[i] = tanh(sound(t)); // too loud gets squeezed, not cut off
    }
}

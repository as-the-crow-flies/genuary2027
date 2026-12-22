// Sound, made on the GPU one sample after the other, a little ahead of what you hear. In a day:
// `use sound;` and define
//
//   struct Memory { ... }   what the sound remembers from one sample to the next, in `memory`
//   fn sound() -> vec2f     the next sample: where the left and right speaker are, -1 to 1
//
// There are RATE samples in a second. `frame.pointer`, `colour_at` and `pixel_at` work here too.
use hash;

const RATE = 48000.0;

struct Listen {
    start: u32,  // the number of the first sample
    count: u32,
    clicks: u32, // since the samples before these
}

// Four plucked strings: a GPU does four things as fast as one.
struct Strings {
    age: vec4u,
    wave: vec4u,   // its length, in samples...
    part: vec4f,   // ...and the rest of it
    keep: vec4f,   // what is left after going round once
    bright: vec4f,
    burst: vec4f,
    past: vec4f,   // one wave ago, and the samples before that
    past2: vec4f,
    now: vec4f,
}

struct Kept {
    memory: Memory,
    strings: Strings,
    strings2: Strings,
    plucks: u32,
    still: vec2f,
}

@group(0) @binding(3) var<uniform> listen: Listen;
@group(0) @binding(4) var<storage, read_write> kept: Kept;
@group(0) @binding(5) var<storage, read_write> lines: array<f32, 262144>; // past samples: strings, echoes
@group(0) @binding(6) var<storage, read_write> samples: array<vec2f>;

// Copies of what is in `kept`: changing that directly, sample by sample, goes wrong on Metal.
var<private> memory: Memory;
var<private> strings: Strings;
var<private> strings2: Strings;
var<private> plucks: u32;
var<private> sample: u32;

// ---- When ----

// Seconds, as `frame.time`, but for this very sample.
fn now() -> f32 {
    return f32(sample) / RATE;
}

// True for one sample, every so many seconds.
fn every(seconds: f32) -> bool {
    return sample % u32(round(seconds * RATE)) == 0u;
}

// True for one sample, when the mouse or a finger goes down, at `frame.pointer`.
fn clicked() -> bool {
    return listen.clicks > 0u && sample == listen.start;
}

// ---- Tones: keep a phase in `memory`, 0 to 1 over a wave ----

// The phase one sample on: `memory.phase = cycle(memory.phase, 440.0);`
fn cycle(phase: f32, pitch: f32) -> f32 {
    return fract(phase + pitch / RATE);
}

fn sine(phase: f32) -> f32 {
    return sin(6.28318530718 * phase);
}

// Buzzy: all overtones.
fn saw(phase: f32) -> f32 {
    return 2.0 * phase - 1.0;
}

// Noise, -1 to 1.
fn hiss() -> f32 {
    return 2.0 * random(sample) - 1.0;
}

// In Hz: a pentatonic scale from 110 Hz up, five steps to the octave. Everything goes together.
fn scale(step: u32) -> f32 {
    let notes = array<f32, 5>(0.0, 3.0, 5.0, 7.0, 10.0);
    return 110.0 * exp2(f32(step / 5u) + notes[step % 5u] / 12.0);
}

// ---- Shaping ----

// Takes away what is higher than `cutoff` Hz: `memory.low = lowpass(memory.low, x, 800.0);`
fn lowpass(before: f32, x: f32, cutoff: f32) -> f32 {
    return before + (1.0 - exp(-6.28318530718 * cutoff / RATE)) * (x - before);
}

// x and its echoes, `seconds` apart (up to 1.3), each `keep` as loud as the one before. There are
// 4 lines to do this with, 0 to 3; use each once.
fn echo(line: u32, x: f32, seconds: f32, keep: f32) -> f32 {
    const LENGTH = 63488u;
    let start = 8192u + line * LENGTH;
    let back = u32(clamp(seconds * RATE, 1.0, f32(LENGTH - 1u)));
    let y = x + keep * lines[start + (sample + LENGTH - back) % LENGTH];
    lines[start + sample % LENGTH] = y;
    return y;
}

// ---- Plucked strings ----
// A burst of noise goes round a line as long as one wave, and gets softer and duller every time.
// Karplus and Strong 1983, "Digital Synthesis of Plucked-String and Drum Timbres"

// Pluck a string, 50 Hz or higher. `bright` from 0 (a thumb) to 1 (a pick). 8 can ring at once.
fn pluck(pitch: f32, bright: f32) {
    if ((plucks & 4u) == 0u) {
        strings = strung(strings, plucks & 3u, pitch, bright);
    } else {
        strings2 = strung(strings2, plucks & 3u, pitch, bright);
    }
    plucks++;
}

// The sound of all strings: call it once per sample.
fn plucked() -> f32 {
    strings = ring(strings, vec4u(0u, 1024u, 2048u, 3072u));
    strings2 = ring(strings2, vec4u(4096u, 5120u, 6144u, 7168u));
    return dot(strings.now + strings2.now, vec4f(1.0));
}

fn strung(before: Strings, k: u32, pitch: f32, bright: f32) -> Strings {
    var s = before;
    let wave = RATE / pitch - 0.5; // the averaging below takes half a sample
    let one = vec4u(0u, 1u, 2u, 3u) == vec4u(k);
    s.age = select(s.age, vec4u(0u), one);
    s.wave = select(s.wave, vec4u(u32(wave)), one);
    s.part = select(s.part, vec4f(fract(wave)), one);
    s.keep = select(s.keep, vec4f(pow(0.001, 1.0 / (pitch * 2.5))), one); // 60 dB in 2.5 s
    s.bright = select(s.bright, vec4f(mix(0.1, 1.0, bright)), one);
    s.burst = select(s.burst, vec4f(0.0), one);
    s.past = select(s.past, vec4f(0.0), one);
    s.past2 = select(s.past2, vec4f(0.0), one);
    return s;
}

// One sample on. `line`: where in `lines` each has its past.
fn ring(before: Strings, line: vec4u) -> Strings {
    var s = before;
    let from_line = line + ((vec4u(sample) - s.wave) & vec4u(1023u));
    let old = vec4f(lines[from_line.x], lines[from_line.y], lines[from_line.z], lines[from_line.w]);
    let past = select(vec4f(0.0), old, s.age >= s.wave);
    let noise = select(vec4f(0.0), hiss4(s.age + 5u * line), s.age < s.wave);
    s.burst += s.bright * (noise - s.burst);
    s.now = s.burst + s.keep * 0.5 * (mix(past, s.past, s.part) + mix(s.past, s.past2, s.part));
    s.past2 = s.past;
    s.past = past;
    s.age += vec4u(1u);
    let to_line = line + (sample & 1023u);
    lines[to_line.x] = s.now.x;
    lines[to_line.y] = s.now.y;
    lines[to_line.z] = s.now.z;
    lines[to_line.w] = s.now.w;
    return s;
}

// Noise, -1 to 1, four times: `hash` from hash.wgsl.
fn hiss4(seed: vec4u) -> vec4f {
    let state = seed * 747796405u + 2891336453u;
    let word = ((state >> ((state >> vec4u(28u)) + 4u)) ^ state) * 277803737u;
    return vec4f(((word >> vec4u(22u)) ^ word) >> vec4u(8u)) / 8388608.0 - 1.0;
}

// ---- The pass ----

@compute @workgroup_size(1)
fn sound_pass() {
    // Bound, also when the day doesn't look at them.
    _ = frame.time;
    _ = painted;
    _ = shapes;
    _ = lines[0];

    memory = kept.memory;
    strings = kept.strings;
    strings2 = kept.strings2;
    plucks = kept.plucks;
    var still = kept.still;
    for (var i = 0u; i < listen.count; i++) {
        sample = listen.start + i;
        let x = sound();
        // Take out what doesn't move, and squeeze what is too loud instead of cutting it off.
        still += 0.002 * (x - still);
        samples[i] = tanh(x - still);
    }
    kept.memory = memory;
    kept.strings = strings;
    kept.strings2 = strings2;
    kept.plucks = plucks;
    kept.still = still;
}

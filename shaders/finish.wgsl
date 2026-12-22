// The way out of the artboard: to the screen (letterboxed), to 8 bits for a PNG or the
// video, or added up for motion blur. Used by the kit (src/finish.rs), not by sketches.
use fullscreen;

struct Params {
    rect: vec4f,   // where the artboard goes in the target: x, y, width, height in pixels
    gain: f32,     // 1, or 1 / sub-frames when they were added up
    overlay: u32,  // 1: dim what Instagram's 3:4 grid crops away (`O`)
    noise: u32,    // changes every frame, for the dither
    _pad: u32,
}

@group(0) @binding(0) var image: texture_2d<f32>;
@group(0) @binding(1) var bilinear: sampler;
@group(0) @binding(2) var<uniform> params: Params;

// The artboard's linear colour at a pixel of the target, and where on the artboard (0..1).
fn artboard_at(position: vec2f) -> vec4f {
    let uv = (position - params.rect.xy) / params.rect.zw;
    if (any(uv < vec2f(0.0)) || any(uv > vec2f(1.0))) {
        return vec4f(0.0, 0.0, 0.0, -1.0);
    }
    return vec4f(textureSampleLevel(image, bilinear, uv, 0.0).rgb * params.gain, uv.x);
}

// To 8 bits: sRGB, and a triangular dither of ±1 step, so gradients don't band (Instagram's
// encoder makes bands worse).
fn encode(linear: vec3f, position: vec2f) -> vec4f {
    let c = clamp(linear, vec3f(0.0), vec3f(1.0));
    let srgb = select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308));
    let p = vec2u(position);
    let a = hash(p.x + hash(p.y + hash(params.noise)));
    let b = hash(a);
    let dither = (f32(a >> 8u) - f32(b >> 8u)) / 16777216.0 / 255.0;
    return vec4f(srgb + dither, 1.0);
}

fn hash(x: u32) -> u32 {
    let state = x * 747796405u + 2891336453u;
    let word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

@fragment
fn screen(@builtin(position) position: vec4f) -> @location(0) vec4f {
    let s = artboard_at(position.xy);
    if (s.a < 0.0) {
        return vec4f(0.0, 0.0, 0.0, 1.0);
    }
    var colour = s.rgb;
    if (params.overlay == 1u) {
        // The profile grid shows a centred 3:4 crop.
        let aspect = params.rect.z / params.rect.w;
        let half = 0.5 * min(1.0, 0.75 / aspect);
        if (abs(s.a - 0.5) > half) {
            colour *= 0.25;
        }
    }
    return encode(colour, position.xy);
}

@fragment
fn still(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return encode(artboard_at(position.xy).rgb, position.xy);
}

@fragment
fn add(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return vec4f(artboard_at(position.xy).rgb, 1.0);
}

// The way out of the artboard: to the screen (letterboxed), to 8 bits for a PNG or the
// video, or added up for motion blur. Smooths the edges. Used by src/finish.rs, not by days.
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

// Where a pixel of the target is on the artboard: 0 to 1, or beside it.
fn on_artboard(position: vec2f) -> vec2f {
    return (position - params.rect.xy) / params.rect.zw;
}

// The artboard's linear colour.
fn artboard(uv: vec2f) -> vec3f {
    return textureSampleLevel(image, bilinear, uv, 0.0).rgb * params.gain;
}

// The same without jagged edges, as there is only one ray per pixel: where the brightness changes, the
// average of a few places along the edge. As FXAA (Timothy Lottes, 2009), in its simplest form.
fn smoothed(uv: vec2f) -> vec3f {
    let pixel = 1.0 / vec2f(textureDimensions(image));
    let colour = artboard(uv);
    let middle = bright(colour);
    let a = bright(artboard(uv + vec2f(-0.5, -0.5) * pixel));
    let b = bright(artboard(uv + vec2f(0.5, -0.5) * pixel));
    let c = bright(artboard(uv + vec2f(-0.5, 0.5) * pixel));
    let d = bright(artboard(uv + vec2f(0.5, 0.5) * pixel));
    let least = min(middle, min(min(a, b), min(c, d)));
    let most = max(middle, max(max(a, b), max(c, d)));
    if (most - least < CONTRAST) { return colour; }

    // Along the edge. The flatter it is, the longer its steps, and the further this has to look.
    let edge = vec2f(c + d - a - b, a + c - b - d);
    let along = edge / (length(edge) + 1e-4);
    let reach = pixel * along / (min(abs(along.x), abs(along.y)) + 1.0 / REACH);
    let near = 0.5 * (artboard(uv - reach / 6.0) + artboard(uv + reach / 6.0));
    let wide = 0.5 * near + 0.25 * (artboard(uv - 0.5 * reach) + artboard(uv + 0.5 * reach));
    // Brighter or darker than all around: that was something else.
    let found = bright(wide);
    return select(wide, near, found < least || found > most);
}

const CONTRAST = 0.03; // what counts as an edge, of 1
const REACH = 8.0;     // pixels, at most

fn bright(colour: vec3f) -> f32 {
    return sqrt(dot(max(colour, vec3f(0.0)), vec3f(0.2126, 0.7152, 0.0722)));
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
    let uv = on_artboard(position.xy);
    if (any(uv < vec2f(0.0)) || any(uv > vec2f(1.0))) {
        return vec4f(1.0); // the wall around it
    }
    var colour = smoothed(uv);
    if (params.overlay == 1u) {
        // The profile grid shows a centred 3:4 crop.
        let aspect = params.rect.z / params.rect.w;
        let half = 0.5 * min(1.0, 0.75 / aspect);
        if (abs(uv.x - 0.5) > half) {
            colour *= 0.25;
        }
    }
    return encode(colour, position.xy);
}

@fragment
fn still(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return encode(smoothed(on_artboard(position.xy)), position.xy);
}

@fragment
fn add(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return vec4f(artboard(on_artboard(position.xy)), 1.0);
}

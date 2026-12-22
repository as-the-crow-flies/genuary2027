// The chemicals as colour: B, through a palette.
use frame;
use fullscreen;
use colour;

@group(0) @binding(1) var state: texture_2d<f32>;
@group(0) @binding(3) var bilinear: sampler;

@fragment
fn fs(@builtin(position) position: vec4f) -> @location(0) vec4f {
    let uv = position.xy / frame.size;
    let ab = textureSampleLevel(state, bilinear, uv, 0.0).rg;
    let t = smoothstep(0.1, 0.4, ab.y);
    let colour = mix_oklab(hex(0xf2ead8u), hex(0x1d2b53u), t);
    // A thin bright edge where the front of B advances.
    let edge = smoothstep(0.15, 0.25, ab.y) * (1.0 - smoothstep(0.25, 0.35, ab.y));
    return vec4f(colour + 0.4 * edge * hex(0xff7a59u), 1.0);
}

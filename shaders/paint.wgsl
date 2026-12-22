// For `paint`: ways to turn what is at a pixel into its colour.

// As it really looks. `paint` returns colours for the screen, 0 to 1: `tonemap` makes them.
fn natural(s: Surface) -> vec3f {
    return tonemap(fogged(s.colour * s.light + s.gloss, s));
}

// A colour with the day's fog and glow in front of it.
fn fogged(colour: vec3f, s: Surface) -> vec3f {
    return colour * s.clear + s.fog;
}

// Light in flat steps, `steps` of them from black to 1, and on above it. Keeps its hue.
fn bands(light: vec3f, steps: f32) -> vec3f {
    let bright = sqrt(brightness(light)); // about as even as the eye sees it
    let flat = (floor(bright * steps) + 0.5) / steps;
    return light * flat * flat / max(bright * bright, 1e-6);
}

// Dots in a grid at 45 degrees, `size` apart: 1 in a dot, 0 beside it. `amount` is how much they
// cover, 0 to 1. `p` is the `pixel` of a surface. Every dot is an edge that asks for more rays, so small
// dots everywhere make a day 3 to 4 times slower.
fn halftone(p: vec2f, size: f32, amount: f32) -> f32 {
    let q = rotate(p, 0.7853982) / size;
    let radius = 0.72 * sqrt(clamp(amount, 0.0, 1.0));
    return clamp((radius - length(fract(q) - 0.5)) * size + 0.5, 0.0, 1.0);
}

// For `paint` and `ink`: ways to turn the layers of a pixel into a picture. Sizes are in pixels
// of a 1080 wide picture.

// As it really looks. `paint` returns colours for the screen, 0 to 1: `tonemap` makes them.
fn natural(g: Layers) -> vec3f {
    return tonemap(fogged(g.albedo * g.light + g.gloss, g));
}

// A colour with the day's fog and glow in front of it.
fn fogged(colour: vec3f, g: Layers) -> vec3f {
    return colour * g.clear + g.fog;
}

// Light in flat steps, `steps` of them from black to 1, and on above it. Keeps its hue.
fn bands(light: vec3f, steps: f32) -> vec3f {
    let bright = sqrt(brightness(light)); // about as even as the eye sees it
    let flat = (floor(bright * steps) + 0.5) / steps;
    return light * flat * flat / max(bright * bright, 1e-6);
}

// Dots in a grid at 45 degrees, `size` apart: 1 in a dot, 0 beside it. `amount` is how much they
// cover, 0 to 1. Best in `ink`: in `paint` every dot is an edge that asks for more rays, which takes
// 3 to 4 times as long.
fn halftone(p: vec2f, size: f32, amount: f32) -> f32 {
    let q = rotate(p, 0.7853982) / size;
    let radius = 0.72 * sqrt(clamp(amount, 0.0, 1.0));
    return clamp((radius - length(fract(q) - 0.5)) * size + 0.5, 0.0, 1.0);
}

// Only in `ink`: 1 on lines, `width` wide, where the id, the depth or the normal jumps.
// Fades in the fog, like what it goes around. Things thinner than a pixel get a broken line.
fn outline(p: vec2f, width: f32) -> f32 {
    let here = pixel_at(p);
    var line = 0.0;
    var near = here.depth;
    // Four pairs of points opposite each other, around p.
    for (var i = 0; i < 4; i++) {
        let angle = 0.7853982 * (f32(i) + 0.25);
        let across = 0.5 * width * vec2f(cos(angle), sin(angle));
        let a = pixel_at(p + across);
        let b = pixel_at(p - across);
        // On anything flat 1 / depth changes evenly, also on a floor that runs away from you.
        let jump = abs(here.depth / a.depth + here.depth / b.depth - 2.0);
        let bend = 1.0 - min(dot(here.normal, a.normal), dot(here.normal, b.normal));
        let other = f32(a.id != here.id || b.id != here.id);
        near = min(near, min(a.depth, b.depth));
        line += max(other, max(smoothstep(0.03, 0.1, jump), smoothstep(0.2, 0.5, bend)));
    }
    return smoothstep(0.0, 0.75, line / 4.0) * exp(-FOG * near);
}

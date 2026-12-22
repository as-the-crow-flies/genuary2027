// Constants and small helpers.

const PI: f32 = 3.14159265359;
const TAU: f32 = 6.28318530718;

// Map `x` from [a, b] to [c, d].
fn remap(x: f32, a: f32, b: f32, c: f32, d: f32) -> f32 {
    return c + (x - a) * (d - c) / (b - a);
}

// A 2D rotation by `angle` radians: `rotation(a) * p`.
fn rotation(angle: f32) -> mat2x2f {
    let c = cos(angle);
    let s = sin(angle);
    return mat2x2f(c, s, -s, c);
}

// Corner of a quad from two triangles: draw 6 vertices per instance. (-1, -1) .. (1, 1).
fn quad_corner(vertex: u32) -> vec2f {
    var corners = array<vec2f, 6>(
        vec2f(-1.0, -1.0), vec2f(1.0, -1.0), vec2f(1.0, 1.0),
        vec2f(-1.0, -1.0), vec2f(1.0, 1.0), vec2f(-1.0, 1.0),
    );
    return corners[vertex % 6u];
}

// Coverage of a shape at distance `d` (negative inside), anti-aliased over `width`
// (one pixel: fwidth(d), or 2 / short side in centred coordinates).
fn fill(d: f32, width: f32) -> f32 {
    return clamp(0.5 - d / width, 0.0, 1.0);
}

// Coverage of a line of thickness `thickness` along the zero of `d`.
fn stroke(d: f32, thickness: f32, width: f32) -> f32 {
    return fill(abs(d) - 0.5 * thickness, width);
}

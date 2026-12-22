// Distances to shapes, negative inside, and ways to move and combine them.
// Many more: https://iquilezles.org/articles/distfunctions/

fn sphere(p: vec3f, radius: f32) -> f32 {
    return length(p) - radius;
}

// `half` is half the size, rounding included.
fn box(p: vec3f, half: vec3f, round: f32) -> f32 {
    let q = abs(p) - half + round;
    return length(max(q, vec3f(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0) - round;
}

// Around the y axis.
fn torus(p: vec3f, radius: f32, tube: f32) -> f32 {
    return length(vec2f(length(p.xz) - radius, p.y)) - tube;
}

// Along the y axis.
fn cylinder(p: vec3f, radius: f32, half: f32) -> f32 {
    let d = abs(vec2f(length(p.xz), p.y)) - vec2f(radius, half);
    return min(max(d.x, d.y), 0.0) + length(max(d, vec2f(0.0)));
}

// From a to b, with round ends.
fn capsule(p: vec3f, a: vec3f, b: vec3f, radius: f32) -> f32 {
    let ab = b - a;
    let s = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0);
    return length(p - a - s * ab) - radius;
}

// Rotate two of the axes: `q = vec3f(rotate(p.xz, angle), p.y).xzy`, or assign to parts.
fn rotate(p: vec2f, angle: f32) -> vec2f {
    let c = cos(angle);
    let s = sin(angle);
    return vec2f(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Endless copies, `period` apart.
fn repeat(p: vec3f, period: vec3f) -> vec3f {
    return p - period * round(p / period);
}

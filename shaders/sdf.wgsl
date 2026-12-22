// Distances to shapes, negative inside, and ways to change them. After Inigo Quilez, who has
// pictures of them all: https://iquilezles.org/articles/distfunctions/
//
// Shapes are around the origin, upright along y, and exact, unless it says otherwise. `half` is
// half a size, angles are in radians. To combine shapes: `op_union` and more in render.wgsl.

// ---- Helpers ----

// How far p is from the y axis, and how high: a round shape is flat there.
fn around(p: vec3f) -> vec2f {
    return vec2f(length(p.xz), p.y);
}

// Puts what stands upright between a and b instead: sdf_cylinder(between(p, a, b), 0.1, 0.5 *
// distance(a, b)). For shapes that are round, as it doesn't say which way they face.
fn between(p: vec3f, a: vec3f, b: vec3f) -> vec3f {
    let q = p - 0.5 * (a + b);
    let y = dot(q, normalize(b - a));
    return vec3f(sqrt(max(dot(q, q) - y * y, 0.0)), y, 0.0);
}

// The distance to where two (or three) things at right angles overlap.
fn overlap(d: vec2f) -> f32 {
    return length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0);
}

fn overlap3(d: vec3f) -> f32 {
    return length(max(d, vec3f(0.0))) + min(max(d.x, max(d.y, d.z)), 0.0);
}

fn segment2(p: vec2f, a: vec2f, b: vec2f) -> f32 {
    let ab = b - a;
    return length(p - a - saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9)) * ab);
}

// ---- Balls ----

fn sdf_sphere(p: vec3f, radius: f32) -> f32 {
    return length(p) - radius;
}

// Not exact: too small, away from it.
fn sdf_ellipsoid(p: vec3f, half: vec3f) -> f32 {
    let k = length(p / half);
    return k * (k - 1.0) / max(length(p / (half * half)), 1e-6);
}

// The part of a ball above y = height.
fn sdf_cut_sphere(p: vec3f, radius: f32, height: f32) -> f32 {
    let q = around(p);
    let rim = vec2f(sqrt(radius * radius - height * height), height);
    let ball = length(q) - radius;
    if (ball < 0.0 && q.y > height) { return max(ball, height - q.y); }
    if (q.y <= height && q.x < rim.x) { return height - q.y; }
    if (rim.x * q.y > rim.y * q.x) { return ball; }
    return length(q - rim);
}

// A bowl: the skin of a ball, `thick` to both sides, below y = height.
fn sdf_cut_hollow_sphere(p: vec3f, radius: f32, height: f32, thick: f32) -> f32 {
    let q = around(p);
    let rim = vec2f(sqrt(radius * radius - height * height), height);
    if (rim.x * q.y > rim.y * q.x) { return length(q - rim) - thick; }
    return abs(length(q) - radius) - thick;
}

// A ball without another one, of radius `bite`, that is `away` above it.
fn sdf_death_star(p: vec3f, radius: f32, bite: f32, away: f32) -> f32 {
    let q = around(p);
    let y = 0.5 * (radius * radius - bite * bite + away * away) / away;
    let rim = vec2f(sqrt(max(radius * radius - y * y, 0.0)), y);
    if (q.y * rim.x - q.x * rim.y > away * max(rim.x - q.x, 0.0)) { return length(q - rim); }
    return max(length(q) - radius, bite - length(q - vec2f(0.0, away)));
}

// A scoop: the part of a ball within `angle` of straight up.
fn sdf_solid_angle(p: vec3f, radius: f32, angle: f32) -> f32 {
    let q = around(p);
    let edge = vec2f(sin(angle), cos(angle));
    let side = segment2(q, vec2f(0.0), radius * edge);
    if (q.x * edge.y > q.y * edge.x) { return side; }
    return max(length(q) - radius, -side);
}

// A lens, `width` in radius, with its points at y = -half and half.
fn sdf_vesica(p: vec3f, width: f32, half: f32) -> f32 {
    let q = vec2f(length(p.xz), abs(p.y));
    let away = 0.5 * (half * half - width * width) / width;
    if (q.x * half < away * (q.y - half)) { return length(q - vec2f(0.0, half)); }
    return length(q + vec2f(away, 0.0)) - away - width;
}

// ---- Boxes and other flat sides ----

// `round`: the radius of its edges, within `half`.
fn sdf_box(p: vec3f, half: vec3f, round: f32) -> f32 {
    return overlap3(abs(p) - half + round) - round;
}

// The edges of a box only, bars of 2 `thick`.
fn sdf_box_frame(p: vec3f, half: vec3f, thick: f32) -> f32 {
    let q = abs(p);
    let bar = abs(q - half + thick) - thick;
    return min(overlap3(vec3f(q.x - half.x, bar.yz)),
           min(overlap3(vec3f(bar.x, q.y - half.y, bar.z)), overlap3(vec3f(bar.xy, q.z - half.z))));
}

// Below it is inside. `normal` is 1 long.
fn sdf_plane(p: vec3f, normal: vec3f, height: f32) -> f32 {
    return dot(p, normal) - height;
}

// 3 sides: triangular, 6: hexagonal. `radius` is to the middle of a side.
fn sdf_prism(p: vec3f, sides: f32, radius: f32, half: f32) -> f32 {
    let part = 6.28318530718 / sides;
    let angle = atan2(p.x, p.z);
    let a = angle - part * round(angle / part);
    let q = length(p.xz) * vec2f(abs(sin(a)), cos(a)) - radius * vec2f(tan(0.5 * part), 1.0);
    return op_extrusion(length(vec2f(max(q.x, 0.0), q.y)) * sign(q.y), p.y, half);
}

// A diamond, seen from above.
fn sdf_rhombus(p: vec3f, half: vec3f) -> f32 {
    let q = abs(p.xz);
    let outside = sign(q.x / half.x + q.y / half.z - 1.0);
    return op_extrusion(outside * segment2(q, vec2f(half.x, 0.0), vec2f(0.0, half.z)), p.y, half.y);
}

// `size` is from the middle to its points.
fn sdf_octahedron(p: vec3f, size: f32) -> f32 {
    let q = abs(p);
    let above = (q.x + q.y + q.z - size) / 3.0;
    if (all(q >= vec3f(above))) { return 1.7320508 * above; }
    let x = vec3f(size, 0.0, 0.0);
    return min(sdf_capsule(q, x, x.yxz, 0.0), min(sdf_capsule(q, x.yxz, x.yzx, 0.0), sdf_capsule(q, x.yzx, x, 0.0)));
}

// On a square, 2 `half` wide, at y = 0.
fn sdf_pyramid(p: vec3f, half: f32, height: f32) -> f32 {
    let a = abs(p.xz);
    let q = vec3f(max(a.x, a.y), p.y, min(a.x, a.y));
    let slope = dot(q - vec3f(half, 0.0, 0.0), normalize(vec3f(height, half, 0.0)));
    if (p.y > 0.0 && slope < 0.0) { return max(-p.y, slope); }
    let base = length(vec3f(max(a - half, vec2f(0.0)), p.y));
    return min(base, sdf_triangle(q, vec3f(0.0, height, 0.0), vec3f(half, 0.0, half), vec3f(half, 0.0, -half)));
}

// Endlessly thin: take something off to see it.
fn sdf_triangle(p: vec3f, a: vec3f, b: vec3f, c: vec3f) -> f32 {
    let n = cross(b - a, c - a);
    if (dot(cross(n, b - a), p - a) > 0.0 && dot(cross(n, c - b), p - b) > 0.0 && dot(cross(n, a - c), p - c) > 0.0) {
        return abs(dot(p - a, normalize(n)));
    }
    return min(sdf_capsule(p, a, b, 0.0), min(sdf_capsule(p, b, c, 0.0), sdf_capsule(p, c, a, 0.0)));
}

// As thin. Its corners, in order, are in one plane.
fn sdf_quad(p: vec3f, a: vec3f, b: vec3f, c: vec3f, d: vec3f) -> f32 {
    return min(sdf_triangle(p, a, b, c), sdf_triangle(p, a, c, d));
}

// ---- Rings, cylinders and cones ----

fn sdf_torus(p: vec3f, radius: f32, tube: f32) -> f32 {
    return length(vec2f(length(p.xz) - radius, p.y)) - tube;
}

// An arc that stands up, to `angle` on both sides of its top.
fn sdf_capped_torus(p: vec3f, radius: f32, tube: f32, angle: f32) -> f32 {
    let q = vec3f(abs(p.x), p.yz);
    let end = vec2f(sin(angle), cos(angle));
    if (q.x * end.y > q.y * end.x) { return length(q - vec3f(radius * end, 0.0)) - tube; }
    return length(vec2f(length(q.xy) - radius, q.z)) - tube;
}

// Of a chain: a ring that stands up, cut in two, with `half` of straight tube up and down.
fn sdf_link(p: vec3f, half: f32, radius: f32, tube: f32) -> f32 {
    return length(vec2f(length(vec2f(p.x, max(abs(p.y) - half, 0.0))) - radius, p.z)) - tube;
}

// From a to b, with round ends.
fn sdf_capsule(p: vec3f, a: vec3f, b: vec3f, radius: f32) -> f32 {
    let ab = b - a;
    return length(p - a - saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9)) * ab) - radius;
}

fn sdf_cylinder(p: vec3f, radius: f32, half: f32) -> f32 {
    return overlap(vec2f(length(p.xz) - radius, abs(p.y) - half));
}

fn sdf_rounded_cylinder(p: vec3f, radius: f32, half: f32, round: f32) -> f32 {
    return sdf_cylinder(p, radius - round, half - round) - round;
}

fn sdf_infinite_cylinder(p: vec3f, radius: f32) -> f32 {
    return length(p.xz) - radius;
}

fn sdf_cone(p: vec3f, radius: f32, half: f32) -> f32 {
    return sdf_capped_cone(p, radius, 0.0, half);
}

fn sdf_capped_cone(p: vec3f, bottom: f32, top: f32, half: f32) -> f32 {
    let q = around(p);
    let a = vec2f(bottom, -half);
    let b = vec2f(top, half);
    let d = min(segment2(q, a, b), min(segment2(q, vec2f(0.0, -half), a), segment2(q, vec2f(0.0, half), b)));
    let inside = abs(q.y) < half && q.x < mix(bottom, top, 0.5 + 0.5 * q.y / half);
    return select(d, -d, inside);
}

// Its point is up, at the origin. `angle` is from its middle to its side.
fn sdf_infinite_cone(p: vec3f, angle: f32) -> f32 {
    let q = vec2f(length(p.xz), -p.y);
    let side = vec2f(sin(angle), cos(angle));
    let d = length(q - max(dot(q, side), 0.0) * side);
    return select(d, -d, q.x * side.y < q.y * side.x);
}

// Around two balls: at the origin, and `height` above it.
fn sdf_round_cone(p: vec3f, bottom: f32, top: f32, height: f32) -> f32 {
    let q = around(p);
    let lean = (bottom - top) / height;
    let side = vec2f(sqrt(1.0 - lean * lean), lean); // straight out of it
    let along = q.y * side.x - q.x * side.y;
    if (along < 0.0) { return length(q) - bottom; }
    if (along > height * side.x) { return length(q - vec2f(0.0, height)) - top; }
    return dot(q, side) - bottom;
}

// ---- Operations on a distance ----
// Also: `s * sdf_sphere(p / s, 1.0)` scales, and `d + 0.02 * sin(20.0 * p.x)` displaces (not exact).

fn op_round(d: f32, radius: f32) -> f32 {
    return d - radius;
}

// Only a skin, `thick` to both sides.
fn op_onion(d: f32, thick: f32) -> f32 {
    return abs(d) - thick;
}

// Gives a flat shape a height: `d` is its distance, `y` how far up p is.
fn op_extrusion(d: f32, y: f32, half: f32) -> f32 {
    return overlap(vec2f(d, abs(y) - half));
}

// `min`, but smooth: `k` thicker in between. `-smooth_min(-a, -b, k)` is a smooth `max`.
fn smooth_min(a: f32, b: f32, k: f32) -> f32 {
    let h = max(1.0 - abs(a - b) / (4.0 * k), 0.0);
    return min(a, b) - k * h * h;
}

// ---- Operations on p: do them before the shape ----

// Turns a flat shape around the y axis, `radius` away from it.
fn op_revolution(p: vec3f, radius: f32) -> vec2f {
    return vec2f(length(p.xz) - radius, p.y);
}

// Pulls a shape apart, `half` to both sides, and fills what is between.
fn op_elongate(p: vec3f, half: vec3f) -> vec3f {
    return p - clamp(p, -half, half);
}

// The same on both sides: x and -x.
fn op_symmetry(p: vec3f) -> vec3f {
    return vec3f(abs(p.x), p.yz);
}

// Endless copies, `period` apart.
fn op_repetition(p: vec3f, period: vec3f) -> vec3f {
    return p - period * round(p / period);
}

// Copies, `count` of them on every side of the first.
fn op_limited_repetition(p: vec3f, period: vec3f, count: vec3f) -> vec3f {
    return p - period * clamp(round(p / period), -count, count);
}

// Around the y axis, `turn` radians per unit. Not exact, as with `op_bend`: the distance is too
// large, so make what comes out smaller if you see holes.
fn op_twist(p: vec3f, turn: f32) -> vec3f {
    let q = rotate(p.xz, turn * p.y);
    return vec3f(q.x, p.y, q.y);
}

// Bends what lies along x, up or down.
fn op_bend(p: vec3f, turn: f32) -> vec3f {
    return vec3f(rotate(p.xy, turn * p.x), p.z);
}

// Two of the axes: `q = vec3f(rotate(p.xz, angle), p.y).xzy`, or assign to parts.
fn rotate(p: vec2f, angle: f32) -> vec2f {
    let c = cos(angle);
    let s = sin(angle);
    return vec2f(c * p.x - s * p.y, s * p.x + c * p.y);
}

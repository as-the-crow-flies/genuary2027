// Smooth noise: gradient (Perlin-like) in 2D and 3D, fbm, and curl for flow fields.
// All roughly in [-1, 1]. Shift by a seed for a different field: noise2(p + 17.0 * f32(seed)).
use hash;

fn gradient2(cell: vec2i) -> vec2f {
    let a = 6.28318530718 * unit(hash2(bitcast<vec2u>(cell)));
    return vec2f(cos(a), sin(a));
}

fn noise2(p: vec2f) -> f32 {
    let i = vec2i(floor(p));
    let f = fract(p);
    let u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    let a = dot(gradient2(i), f);
    let b = dot(gradient2(i + vec2i(1, 0)), f - vec2f(1.0, 0.0));
    let c = dot(gradient2(i + vec2i(0, 1)), f - vec2f(0.0, 1.0));
    let d = dot(gradient2(i + vec2i(1, 1)), f - vec2f(1.0, 1.0));
    return 1.4 * mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

fn gradient3(cell: vec3i) -> vec3f {
    let h = hash3(bitcast<vec3u>(cell));
    return random_direction(vec2f(unit(h), unit(hash(h))));
}

fn noise3(p: vec3f) -> f32 {
    let i = vec3i(floor(p));
    let f = fract(p);
    let u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    var corners: array<f32, 8>;
    for (var k = 0; k < 8; k++) {
        let o = vec3i(k & 1, (k >> 1) & 1, (k >> 2) & 1);
        corners[k] = dot(gradient3(i + o), f - vec3f(o));
    }
    let x0 = mix(mix(corners[0], corners[1], u.x), mix(corners[2], corners[3], u.x), u.y);
    let x1 = mix(mix(corners[4], corners[5], u.x), mix(corners[6], corners[7], u.x), u.y);
    return 1.2 * mix(x0, x1, u.z);
}

// Fractal noise: `octaves` layers, each twice as fine and half as strong.
fn fbm2(p: vec2f, octaves: i32) -> f32 {
    var sum = 0.0;
    var amplitude = 0.5;
    var q = p;
    for (var i = 0; i < octaves; i++) {
        sum += amplitude * noise2(q);
        q = mat2x2f(1.6, 1.2, -1.2, 1.6) * q; // rotated, so the layers don't line up
        amplitude *= 0.5;
    }
    return sum;
}

fn fbm3(p: vec3f, octaves: i32) -> f32 {
    var sum = 0.0;
    var amplitude = 0.5;
    var q = p;
    for (var i = 0; i < octaves; i++) {
        sum += amplitude * noise3(q);
        q = 2.0 * q + vec3f(17.1, 31.7, 5.3);
        amplitude *= 0.5;
    }
    return sum;
}

// A flow without sources or sinks: the curl of 3D noise at (p, z). Animate with z = time.
fn curl2(p: vec2f, z: f32) -> vec2f {
    let e = 0.01;
    let dx = noise3(vec3f(p + vec2f(e, 0.0), z)) - noise3(vec3f(p - vec2f(e, 0.0), z));
    let dy = noise3(vec3f(p + vec2f(0.0, e), z)) - noise3(vec3f(p - vec2f(0.0, e), z));
    return vec2f(dy, -dx) / (2.0 * e);
}

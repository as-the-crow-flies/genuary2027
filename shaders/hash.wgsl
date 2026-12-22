// Random numbers from hashes. Seed with what should differ, e.g.
//   hash(index ^ hash(frame.seed))  or  hash2(vec2u(position.xy) + frame.seed)

// PCG hash: a well-mixed u32 from a u32.
fn hash(x: u32) -> u32 {
    let state = x * 747796405u + 2891336453u;
    let word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

fn hash2(v: vec2u) -> u32 {
    return hash(v.x ^ hash(v.y));
}

fn hash3(v: vec3u) -> u32 {
    return hash(v.x ^ hash(v.y ^ hash(v.z)));
}

// In [0, 1).
fn unit(bits: u32) -> f32 {
    return f32(bits >> 8u) / 16777216.0;
}

fn random(seed: u32) -> f32 {
    return unit(hash(seed));
}

fn random2(seed: u32) -> vec2f {
    let a = hash(seed);
    return vec2f(unit(a), unit(hash(a)));
}

fn random3(seed: u32) -> vec3f {
    let a = hash(seed);
    let b = hash(a);
    return vec3f(unit(a), unit(b), unit(hash(b)));
}

// Normally distributed, with mean 0 and deviation 1 (Box-Muller), from two in [0, 1).
fn gaussian(u: vec2f) -> f32 {
    return sqrt(-2.0 * log(1.0 - u.x)) * cos(6.28318530718 * u.y);
}

// A point in the unit disc, evenly spread.
fn random_disc(u: vec2f) -> vec2f {
    let a = 6.28318530718 * u.y;
    return sqrt(u.x) * vec2f(cos(a), sin(a));
}

// A direction on the unit sphere, evenly spread.
fn random_direction(u: vec2f) -> vec3f {
    let z = 1.0 - 2.0 * u.x;
    let a = 6.28318530718 * u.y;
    let s = sqrt(max(0.0, 1.0 - z * z));
    return vec3f(s * cos(a), s * sin(a), z);
}

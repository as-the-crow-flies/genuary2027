// Gray-Scott reaction-diffusion: two chemicals, A (red) and B (green). B eats A and grows;
// A is fed in, B dies off. FEED and KILL pick the pattern: spots, stripes, mazes, mitosis.
// See https://www.karlsims.com/rd.html (and its map of FEED and KILL).
use frame;
use hash;

const FEED: f32 = 0.037;
const KILL: f32 = 0.06;
const DIFFUSE_A: f32 = 1.0;
const DIFFUSE_B: f32 = 0.5;

@group(0) @binding(1) var state: texture_2d<f32>;
@group(0) @binding(2) var next: texture_storage_2d<rgba16float, write>;

@compute @workgroup_size(8, 8)
fn init(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(next);
    if (any(id.xy >= size)) { return; }
    // All A, and B in a few seeded discs.
    var b = 0.0;
    for (var i = 0u; i < 12u; i++) {
        let centre = random2(i ^ hash(frame.seed)) * vec2f(size);
        let radius = 4.0 + 12.0 * random(i + 99u ^ hash(frame.seed));
        if (distance(vec2f(id.xy), centre) < radius) { b = 1.0; }
    }
    textureStore(next, id.xy, vec4f(1.0, b, 0.0, 1.0));
}

// The 3 × 3 Laplacian, wrapping around the edges.
fn laplacian(p: vec2i, size: vec2i) -> vec2f {
    var sum = vec2f(0.0);
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let weight = select(select(0.05, 0.2, x == 0 || y == 0), -1.0, x == 0 && y == 0);
            let q = (p + vec2i(x, y) + size) % size;
            sum += weight * textureLoad(state, q, 0).rg;
        }
    }
    return sum;
}

@compute @workgroup_size(8, 8)
fn step(@builtin(global_invocation_id) id: vec3u) {
    let size = vec2i(textureDimensions(state));
    let p = vec2i(id.xy);
    if (any(p >= size)) { return; }

    let ab = textureLoad(state, p, 0).rg;
    let reaction = ab.x * ab.y * ab.y;
    let l = laplacian(p, size);
    var a = ab.x + DIFFUSE_A * l.x - reaction + FEED * (1.0 - ab.x);
    var b = ab.y + DIFFUSE_B * l.y + reaction - (KILL + FEED) * ab.y;

    // Paint B where the pointer is down.
    let here = (vec2f(p) + 0.5) / vec2f(size) * frame.size;
    if (frame.down == 1u && distance(here, frame.pointer) < 20.0) {
        b = 1.0;
    }
    textureStore(next, p, vec4f(clamp(a, 0.0, 1.0), clamp(b, 0.0, 1.0), 0.0, 1.0));
}

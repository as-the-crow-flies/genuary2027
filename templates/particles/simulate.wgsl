// The particles: placed by `init`, moved by `step` through a curl-noise flow. The pointer
// pushes them away. Positions are centred coordinates (frame.wgsl's `centred`).
use frame;
use hash;
use noise;

const COUNT: u32 = 65536u; // must match COUNT in main.rs

struct Particle {
    position: vec2f,
    velocity: vec2f,
}

@group(0) @binding(1) var<storage, read_write> particles: array<Particle>;

// The edges of the artboard, in centred coordinates.
fn bounds() -> vec2f {
    return frame.size / min(frame.size.x, frame.size.y);
}

@compute @workgroup_size(64)
fn init(@builtin(global_invocation_id) id: vec3u) {
    let i = id.x;
    if (i >= COUNT) { return; }
    let u = random2(i ^ hash(frame.seed));
    particles[i] = Particle((2.0 * u - 1.0) * bounds(), vec2f(0.0));
}

@compute @workgroup_size(64)
fn step(@builtin(global_invocation_id) id: vec3u) {
    let i = id.x;
    if (i >= COUNT) { return; }
    var p = particles[i];

    let seed = 7.3 * f32(frame.seed % 1000u);
    var force = 0.6 * curl2(1.2 * p.position + seed, 0.1 * frame.time);
    if (has_pointer()) {
        let away = p.position - pointer();
        let push = select(0.2, 1.5, frame.down == 1u);
        force += push * away / (0.01 + dot(away, away));
    }
    // Steer towards the flow; a little drag keeps them calm.
    p.velocity += frame.dt * (4.0 * (force - p.velocity));
    p.position += frame.dt * p.velocity;

    // Gone off the edge: start again somewhere else.
    let b = bounds();
    if (any(abs(p.position) > b)) {
        let u = random2(i ^ hash(frame.index ^ hash(frame.seed)));
        p = Particle((2.0 * u - 1.0) * b, vec2f(0.0));
    }
    particles[i] = p;
}

// A soft dot per particle, added up: where many pass, it glows.
use frame;
use math;
use colour;

struct Particle {
    position: vec2f,
    velocity: vec2f,
}

@group(0) @binding(1) var<storage, read> particles: array<Particle>;

const RADIUS: f32 = 2.0; // pixels

struct Out {
    @builtin(position) position: vec4f,
    @location(0) corner: vec2f,
    @location(1) colour: vec3f,
}

@vertex
fn vs(@builtin(vertex_index) vertex: u32, @builtin(instance_index) instance: u32) -> Out {
    let p = particles[instance];
    let corner = quad_corner(vertex);
    // Centred coordinates to clip space: the short side is -1..1 in both.
    let scale = min(frame.size.x, frame.size.y) / frame.size;
    let pixel = 2.0 / frame.size;
    var out: Out;
    out.position = vec4f(p.position * scale + corner * RADIUS * pixel, 0.0, 1.0);
    out.corner = corner;
    let speed = length(p.velocity);
    out.colour = oklch(0.75, 0.15, 3.5 + 2.0 * speed) * 0.08;
    return out;
}

@fragment
fn fs(in: Out) -> @location(0) vec4f {
    let falloff = exp(-4.0 * dot(in.corner, in.corner));
    return vec4f(in.colour * falloff, 1.0);
}

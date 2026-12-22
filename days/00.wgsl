// 00 · template
use render;

const LOOP: f32 = 8.0;
const FOG: f32 = 0.05;
const LIGHTS: u32 = 2u;

fn camera() -> Camera {
    return Camera(vec3f(1.2, 1.5, 6.5), vec3f(0.0, 0.75, 0.0), 2.2);
}

fn sun() -> Sun {
    return Sun(vec3f(-0.7, 0.6, 0.5), 0.5 * vec3f(1.0, 0.75, 0.55), 0.08);
}

fn sky(ray: vec3f) -> vec3f {
    return mix(vec3f(0.07, 0.06, 0.08), vec3f(0.02, 0.04, 0.09), smoothstep(-0.2, 0.6, ray.y));
}

fn light(i: u32) -> Light {
    // A ball that goes round, and a tube that stands still.
    let ball = vec3f(1.7 * cos(turn()), 0.5 + 0.2 * sin(2.0 * turn()), 1.7 * sin(turn()));
    if (i == 0u) {
        return Light(ball, ball, 0.12, 25.0 * vec3f(1.0, 0.45, 0.15));
    }
    return Light(vec3f(-2.2, 0.3, -1.6), vec3f(-1.0, 2.6, -1.9), 0.04, 20.0 * vec3f(0.15, 0.5, 1.0));
}

fn paint(g: Layers, p: vec2f) -> vec3f {
    return natural(g);
}

fn ink(colour: vec3f, p: vec2f) -> vec3f {
    return colour;
}

fn scene(p: vec3f) -> Surface {
    let floor = surface(p.y, vec3f(0.35), 0.45, 0.0);

    // Wax: light gets a quarter deep into it.
    var q = p - vec3f(0.0, 0.62, 0.0);
    let red = translucent(box(q, vec3f(0.6), 0.08), vec3f(0.8, 0.2, 0.12), 0.35, 0.25);
    let block = carve(red, sphere(q - vec3f(0.35, 0.4, 0.5), 0.5));

    q = p - vec3f(0.0, 1.35 + 0.12 * sin(turn()), 0.0);
    let blob = translucent(sphere(q, 0.35), vec3f(0.9, 0.85, 0.75), 0.3, 0.25);

    let gold = surface(sphere(p - vec3f(1.55, 0.5, -0.6), 0.5), vec3f(1.0, 0.71, 0.29), 0.2, 1.0);
    let drop = glass(sphere(p - vec3f(-0.75, 0.38, 1.6), 0.38), vec3f(0.8, 0.95, 0.9), 0.8, 1.5);
    return join(join(floor, drop), join(melt(block, blob, 0.25), gold));
}

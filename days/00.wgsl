// 00 · template
use render;
use sound;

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

struct Memory {
    hum: f32,
}

fn sound() -> vec2f {
    // A tune, two strings a second: 16 in a loop.
    // if (every(0.5)) {
    //     let tune = array<u32, 16>(5, 7, 9, 12, 10, 7, 9, 5, 3, 7, 8, 10, 7, 5, 4, 2);
    //     pluck(scale(tune[u32(round(2.0 * now())) % 16u]), 0.2);
    // }
    // A string where you click: the lighter the picture there, the higher.
    if (clicked()) {
        let p = on_paper(frame.pointer);
        let light = sqrt(brightness(colour_at(p)));
        pluck(scale(u32(15.0 * pow(saturate(1.25 * light - 0.2), 0.6))), 1.0 - saturate(p.y / 1080.0));
    }
    // A hum that comes and goes with the ball of light.
    memory.hum = cycle(memory.hum, 110.0);
    let near = 0.5 + 0.5 * sin(6.28318530718 * fract(now() / LOOP));
    let x = 0.8 * plucked() + 0.12 * near * sine(memory.hum);
    return vec2f(echo(0u, x, 0.375, 0.3), echo(1u, x, 0.5, 0.3));
}

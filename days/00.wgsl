// 00 · template
use render;
use sound;

const LOOP: f32 = 8.0;
const FOG: f32 = 0.05;
const LIGHTS: u32 = 2u;

fn camera(state: SceneState, frame: Frame) -> Camera {
    return Camera(vec3f(1.2, 1.5, 6.5), vec3f(0.0, 0.75, 0.0), 2.2);
}

fn sun(state: SceneState, frame: Frame) -> Sun {
    return Sun(vec3f(-0.7, 0.6, 0.5), 0.5 * vec3f(1.0, 0.75, 0.55), 0.08);
}

fn sky(ray: vec3f, state: SceneState, frame: Frame) -> vec3f {
    return mix(vec3f(0.07, 0.06, 0.08), vec3f(0.02, 0.04, 0.09), smoothstep(-0.2, 0.6, ray.y));
}

fn paint(s: Surface, state: SceneState, frame: Frame) -> vec3f {
    return natural(s);
}

// The last four balls you dropped.
struct SceneState {
    clicks: u32,
    balls: array<vec4f, 4>, // where, and the radius: 0 for none
}

fn update_scene(state: SceneState, frame: Frame, pointed: Surface) -> SceneState {
    var next = state;
    for (var i = 0u; i < 4u; i++) {
        if (state.balls[i].w > 0.0) { next.balls[i].w = min(state.balls[i].w + 0.5 * frame.dt, 0.15); } // grows
    }
    if (frame.clicks != state.clicks) {
        next.clicks = frame.clicks;
        next.balls[frame.clicks % 4u] = vec4f(pointed.position + 0.15 * pointed.normal, 0.01);
    }
    return next;
}

fn scene(p: vec3f, state: SceneState, frame: Frame) -> Surface {
    let floor = mat_surface(p.y, vec3f(0.35), 0.45, 0.0);

    // Wax: light gets a quarter deep into it.
    var q = p - vec3f(0.0, 0.62, 0.0);
    let red = mat_translucent(sdf_box(q, vec3f(0.6), 0.08), vec3f(0.8, 0.2, 0.12), 0.35, 0.25);
    let block = op_subtraction(red, sdf_sphere(q - vec3f(0.35, 0.4, 0.5), 0.5));

    q = p - vec3f(0.0, 1.35 + 0.12 * sin(turn(frame.time)), 0.0);
    let blob = mat_translucent(sdf_sphere(q, 0.35), vec3f(0.9, 0.85, 0.75), 0.3, 0.25);

    let gold = mat_surface(sdf_sphere(p - vec3f(1.55, 0.5, -0.6), 0.5), vec3f(1.0, 0.71, 0.29), 0.5, 1.0);
    let drop = mat_glass(sdf_sphere(p - vec3f(-0.75, 0.38, 1.6), 0.38), vec3f(0.8, 0.95, 0.9), 0.8, 1.5);
    let things = op_union(op_union(floor, drop), op_union(op_smooth_union(block, blob, 0.0625), gold));

    if (state.clicks == 0u) { return things; }
    let balls = min(min(ball(p, state.balls[0]), ball(p, state.balls[1])),
                    min(ball(p, state.balls[2]), ball(p, state.balls[3])));
    return op_union(things, mat_surface(balls, vec3f(0.9, 0.85, 0.7), 0.4, 0.0));
}

fn ball(p: vec3f, b: vec4f) -> f32 {
    return sdf_sphere(p - b.xyz, b.w);
}

fn lights(p: vec3f, i: u32, state: SceneState, frame: Frame) -> Light {
    if (i == 0u) { // a ball that goes round
        let ball = vec3f(1.7 * cos(turn(frame.time)), 0.5 + 0.2 * sin(2.0 * turn(frame.time)), 1.7 * sin(turn(frame.time)));
        return Light(sdf_sphere(p - ball, 0.12), 0.12, 25.0 * vec3f(1.0, 0.45, 0.15));
    }
    // A tube that stands still.
    let tube = sdf_capsule(p, vec3f(-2.2, 0.3, -1.6), vec3f(-1.0, 2.6, -1.9), 0.04);
    return Light(tube, 0.15, 20.0 * vec3f(0.15, 0.5, 1.0));
}

// The last four strings you plucked.
struct SoundState {
    clicks: u32,
    age: array<u32, 4>, // in samples
    pitch: array<f32, 4>,
}

// A string where you click: the lighter the picture there, the higher.
fn update_sound(state: SoundState, scene: SceneState, frame: Frame, picture: texture_2d<f32>) -> SoundState {
    var next = state;
    for (var i = 0u; i < 4u; i++) { next.age[i]++; }
    if (frame.clicks != state.clicks) {
        next.clicks = frame.clicks;
        let i = frame.clicks % 4u;
        next.age[i] = 0u;
        next.pitch[i] = scale(u32(15.0 * sqrt(brightness(colour_at(picture, frame.pointer)))));
    }
    return next;
}

fn sound(t: f32, state: SoundState) -> vec2f {
    // A hum that comes and goes with the ball of light.
    var x = 0.12 * sine(110.0 * t) * (0.5 + 0.5 * sine(t / LOOP));
    for (var i = 0u; i < 4u; i++) {
        x += 0.5 * pluck(f32(state.age[i]) / RATE, state.pitch[i]);
    }
    return vec2f(x);
}

// In Hz: a pentatonic scale from 110 Hz up, five steps to the octave. Everything goes together.
fn scale(step: u32) -> f32 {
    let notes = array(0.0, 3.0, 5.0, 7.0, 10.0);
    return 110.0 * exp2(f32(step / 5u) + notes[step % 5u] / 12.0);
}

// A string, `age` seconds after it was plucked: a tone and all its overtones, each r times as
// loud as the one before. r shrinks, so the high ones die out first.
fn pluck(age: f32, pitch: f32) -> f32 {
    let r = 0.8 * exp(-4.0 * age);
    let a = 6.28318530718 * fract(pitch * age);
    return r * sin(a) / (1.0 - 2.0 * r * cos(a) + r * r);
}

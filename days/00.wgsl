// 00 - practice
// Water drops. Video and Audio are generated on the GPU.

use render;
use sound;
use hash;
use colour;

const LOOP: f32 = 16.0;
const FOG: f32 = 0.00;
const LIGHTS: u32 = 0u;
const SHADOWS: bool = false;

fn camera() -> Camera {
    return Camera(vec3f(0.0, 5.0, 4.0), vec3f(0.0, 0.0, 0.0), 1.0);
}

fn sun() -> Sun {
    return Sun(normalize(vec3f(0.0, 0.1, -0.1)), vec3f(1.0), 0.1);
}

fn sky(ray: vec3f) -> vec3f {
    return mix(vec3f(0.07, 0.06, 0.08), vec3f(0.02, 0.04, 0.09), smoothstep(-0.2, 0.6, ray.y));
}

fn paint() -> vec3f {
    let r = refract(SURFACE.ray, SURFACE.normal, 0.5);
    let factor = dot(r, vec3f(0.0, -1.0, 1.3));

    let wave = -0.33 + sin(0.3 * SURFACE.pixel.y - 50.0 * SURFACE.position.y);
    let stripes = saturate(0.5 + 5.0 * wave);

    var color = mix_oklab(
        vec3f(oklch(1.0, 0.7, 0.52 * PI)),
        vec3f(oklch(0.05, 0.15, 1.5 * PI)),
        factor
    );

    color = mix_oklab(
        vec3f(0.0),
        color,
        smoothstep(0.0, 0.4, factor)
    );

    color = mix_oklab(
        color,
        vec3f(1.0, 0.5, 0.0),
        length(SURFACE.gloss)
    );

    // return vec3f(SURFACE.gloss);

    return tonemap(1.5 * color * stripes);
}

struct Ripple {
    position: vec2f,
    time: f32,
    amplitude: f32,
    pitch: f32,
    rise: f32,
}

fn new_ripple(position: vec2f, time: f32, seed: u32) -> Ripple {
    let r = random3(seed);
    return Ripple(position, time + 0.3, 0.2 + 0.2 * r.x, 2.0 + r.y, 4.0 + 6.0 * r.z);
}

const MAX_RIPPES = 10u;
const DROPS = 40u;

struct SceneState {
    clicks: u32,
    ripple: u32,
    ripples: array<Ripple, MAX_RIPPES>,
}

fn update_scene() -> SceneState {
    var next = SCENE_STATE;
    if (FRAME.clicks != SCENE_STATE.clicks) {
        next.clicks = FRAME.clicks;
        next.ripple += 1;
        next.ripples[next.ripple % MAX_RIPPES] = new_ripple(SURFACE.position.xz, FRAME.time, time_seed(FRAME.time));
    }
    for (var i = 0u; i < DROPS; i++) {
        // Every drop has its own moment, in its own part of the loop: did that come since the last picture?
        let moment = (f32(i) + random(i)) / f32(DROPS);
        let ago = LOOP * fract(phase(FRAME.time) - moment);
        if (ago < FRAME.dt) {
            next.ripple += 1;
            let position = vec2f(0.0, -3.0) + 10.0 * random_disc(random2(8991u + i));
            next.ripples[next.ripple % MAX_RIPPES] = new_ripple(position, FRAME.time - ago, 200u + i);
        }
    }
    return next;
}

const STEEPEST = 1.0;

fn scene(p: vec3f) -> Surface {
    var height = 0.0;
    var drops = FAR;

    for (var i = 0u; i < MAX_RIPPES; i++) {
        let r = SCENE_STATE.ripples[(SCENE_STATE.ripple - i) % MAX_RIPPES]; // the newest first
        if (since(r.time) > 3.0) { break; } // died out, and so have the ones before it
        height += ripple(p.xz, r);
        drops = min(drops, drop(p, r));
    }

    let water = (p.y - height) / sqrt(1.0 + STEEPEST * STEEPEST);
    return op_smooth_union(
        mat_surface(water, vec3f(1.0), 0.4, 0.0),
        mat_glass(drops, vec3f(1.0), 1.0, 1.333), 0.2);
}

fn drop(p: vec3f, ripple: Ripple) -> f32 {
    let height = -30.0 * since(ripple.time + 0.1);
    return sdf_sphere(p - vec3f(ripple.position.x, height, ripple.position.y), 0.5 * ripple.amplitude);
}

fn ripple(p: vec2f, ripple: Ripple) -> f32 {
    let d = length(vec3f(p - ripple.position, 0.2)) + 4.0;
    let x = 7.0 * ripple.pitch * since(ripple.time) - d;
    let amplitude = 40.0 * ripple.amplitude * exp(-length(x) - length(0.5 * d));

    return amplitude * sin(ripple.pitch * x);
}

fn lights(p: vec3f, i: u32) -> Light {
    return Light();
}

// Every ripple in the scene plucks a string.
fn sound(t: f32) -> vec2f {
    var x = 0.0;
    for (var i = 0u; i < MAX_RIPPES; i++) {
        let ripple = SCENE_STATE.ripples[i];
        if (ripple.time == 0.0) { continue; } // none yet

        let dist = distance(camera().eye, vec3f(ripple.position.x, 0.0, ripple.position.y));
        let amplitude = ripple.amplitude * exp(-0.1 * dist);

        x += amplitude * droplet(ripple);
    }
    return vec2f(x);
}

fn droplet(ripple: Ripple) -> f32 {
    let age = since(ripple.time);
    let pitch = 110.0 + 220.0 * ripple.pitch;
    let fade = 0.1 * pitch;

    if (age < 0.0) { return 0.0; } // still to come

    let tick = 0.1 * sine(10.0 * pitch * age) * exp(-800.0 * age);
    let b = age - 0.02; // the bubble closes a little later
    if (b < 0.0) { return tick; }
    let turns = pitch * (b + 0.5 * ripple.rise * b * b); // the pitch, added up over time
    return tick + sine(turns) * exp(-fade * b);
}

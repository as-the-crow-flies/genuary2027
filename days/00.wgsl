// 00 - practice

use render;
use sound;
use hash;
use colour;

const LOOP: f32 = 8.0;
const FOG: f32 = 0.00;
const LIGHTS: u32 = 0u;
const SHADOWS: bool = false; // true is slower

fn camera() -> Camera {
    return Camera(vec3f(0.0, 5.0, 4.0), vec3f(0.0, 0.0, 0.0), 1.0);
}

fn sun() -> Sun {
    return Sun(normalize(vec3f(0.2, 0.6, -0.4)), 0.5 * vec3f(1.0, 0.75, 0.55), 0.1);
}

fn sky(ray: vec3f) -> vec3f {
    return mix(vec3f(0.07, 0.06, 0.08), vec3f(0.02, 0.04, 0.09), smoothstep(-0.2, 0.6, ray.y));
}

fn paint() -> vec3f {
    let r = refract(SURFACE.ray, SURFACE.normal, 0.5);
    let factor = saturate(1.0 - dot(r, vec3f(0.0, -1.0, 1.0)));
    let color = from_oklch(vec3f(
        factor,
        0.2 * (1.0 - 0.5 * factor),
        0.9 * PI + 2.5 * PI * factor));

    return mix_oklab(color, vec3f(1.0), length(SURFACE.gloss));

    // let shapes = SURFACE.position.xz;

    // return vec3f(shapes, 0.0);
}

struct Ripple {
    position: vec2f,
    time: f32,
    amplitude: f32,
    pitch: f32,
}

fn new_ripple(position: vec2f) -> Ripple {
    let time = FRAME.time + 0.3;
    let amplitude = 0.5 + 0.5 * random(u32(time * 1231239.0));
    let pitch = 1.0 + 2.0 * random(u32(time * 23489237.0));
    return Ripple(position, time, amplitude, pitch);
}

struct SceneState {
    clicks: u32,
    ripple: u32,
    ripples: array<Ripple, 8>,
}

fn update_scene() -> SceneState {
    var next = SCENE_STATE;
    if (FRAME.clicks != SCENE_STATE.clicks) {
        next.clicks = FRAME.clicks;
        next.ripple += 1;
        next.ripples[next.ripple % 8u] = new_ripple(SURFACE.position.xz);
    }
    if (random(u32(FRAME.time * 23238.0)) > 0.99) {
        next.ripple += 1;
        let position = vec2f(0.0, -3.0) + 10.0 * random_disc(random2(u32(FRAME.time * 213812.0)));
        next.ripples[next.ripple % 8u] = new_ripple(position);
    }
    return next;
}

const STEEPEST = 1.0;

fn scene(p: vec3f) -> Surface {
    var height = 0.0;
    var drops = FAR;

    for (var i = 0u; i < 8u; i++) {
        let r = SCENE_STATE.ripples[(SCENE_STATE.ripple - i) % 8u]; // the newest first
        if (since(r.time) > 3.0) { break; } // died out, and so have the ones before it
        height += ripple(p.xz, r);
        drops = min(drops, drop(p, r));
    }

    let water = (p.y - height) / sqrt(1.0 + STEEPEST * STEEPEST);
    return op_smooth_union(
        mat_surface(water, vec3f(1.0), 0.33, 0.0),
        mat_glass(drops, vec3f(1.0), 1.0, 1.333), 0.2);
}

fn drop(p: vec3f, ripple: Ripple) -> f32 {
    let height = -30.0 * since(ripple.time + 0.1);
    return sdf_sphere(p - vec3f(ripple.position.x, height, ripple.position.y), 0.5 * ripple.amplitude);
}

fn ripple(p: vec2f, ripple: Ripple) -> f32 {
    let d = length(vec3f(p - ripple.position, 0.2)) + 4.0;
    let x = 7.0 * ripple.pitch * since(ripple.time) - d;
    let amplitude = 25.0 * ripple.amplitude * exp(-length(x) - length(0.5 * d));

    return amplitude * sin(ripple.pitch * x);
}

fn lights(p: vec3f, i: u32) -> Light {
    return Light();
}

// Every ripple in the scene plucks a string.
fn sound(t: f32) -> vec2f {
    var x = 0.0;
    for (var i = 0u; i < 8u; i++) {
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
    let rise = 8.0 + 8.0 * random(u32(2.0 * ripple.time));

    if (age < 0.0) { return 0.0; } // still to come

    let tick = 0.1 * sine(10.0 * pitch * age) * exp(-800.0 * age);
    let b = age - 0.02; // the bubble closes a little later
    if (b < 0.0) { return tick; }
    let turns = pitch * (b + 0.5 * rise * b * b); // the pitch, added up over time
    return tick + sine(turns) * exp(-fade * b);
}

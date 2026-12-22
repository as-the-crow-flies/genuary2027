// Blobs that melt into each other above a floor, lit by a sun with soft shadows.
use frame;
use fullscreen;
use math;
use sdf3d;
use colour;

// The whole scene: the distance from p to the nearest surface.
fn scene(p: vec3f) -> f32 {
    let a = loop_angle();
    var d = p.y + 1.0; // the floor
    for (var i = 0; i < 4; i++) {
        let k = f32(i);
        // Each blob goes round a whole number of times per loop, so the loop is seamless.
        let centre = vec3f(0.8 * cos(a * (k + 1.0) + k), 0.3 * sin(2.0 * a + k), 0.8 * sin(a + 2.0 * k));
        d = smooth_min3(d, sd_sphere(p - centre, 0.35 + 0.1 * k), 0.4);
    }
    return d;
}

fn normal(p: vec3f) -> vec3f {
    let e = vec2f(1.0, -1.0) * 0.0005;
    return normalize(e.xyy * scene(p + e.xyy) + e.yyx * scene(p + e.yyx)
                   + e.yxy * scene(p + e.yxy) + e.xxx * scene(p + e.xxx));
}

// How much light gets from p to the sun, with a penumbra (Inigo Quilez).
fn shadow(p: vec3f, to_light: vec3f) -> f32 {
    var light = 1.0;
    var t = 0.02;
    for (var i = 0; i < 48 && t < 8.0; i++) {
        let d = scene(p + t * to_light);
        light = min(light, 8.0 * d / t);
        if (light < 0.001) { break; }
        t += clamp(d, 0.02, 0.3);
    }
    return clamp(light, 0.0, 1.0);
}

@fragment
fn fs(@builtin(position) position: vec4f) -> @location(0) vec4f {
    let uv = centred(position.xy);
    let eye = vec3f(3.2 * sin(0.3), 1.2, 3.2 * cos(0.3));
    let ray = camera_ray(eye, vec3f(0.0, -0.2, 0.0), uv, 2.0);
    let sky = mix(hex(0xd8c8b0u), hex(0x6080a0u), clamp(ray.y + 0.3, 0.0, 1.0));

    var t = 0.0;
    var hit = false;
    for (var i = 0; i < 128 && t < 20.0; i++) {
        let d = scene(eye + t * ray);
        if (d < 0.0005 * t) { hit = true; break; }
        t += d;
    }
    if (!hit) {
        return vec4f(sky, 1.0);
    }

    let p = eye + t * ray;
    let n = normal(p);
    let sun = normalize(vec3f(0.6, 0.8, 0.3));
    let albedo = select(hex(0xe06040u), hex(0xc8c0b8u), p.y < -0.99);
    let direct = max(dot(n, sun), 0.0) * shadow(p + 0.001 * n, sun);
    let ambient = 0.5 + 0.5 * n.y;
    let light = 2.5 * direct * vec3f(1.0, 0.9, 0.8) + 0.4 * ambient * hex(0x6080a0u);
    let colour = mix(albedo * light, sky, 1.0 - exp(-0.02 * t * t)); // haze
    return vec4f(tonemap(colour), 1.0);
}

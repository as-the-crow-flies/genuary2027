// Renders a day: marches its SDF and shades it in closed form, without noise. `use render;`
// and define (see days/00.wgsl):
//
//   const LOOP: f32          seconds of the loop
//   const FOG: f32           how much light the air scatters away, per unit of distance
//   const LIGHTS: u32        how many lights there are
//   fn camera() -> Camera
//   fn sun() -> Sun
//   fn sky(ray: vec3f) -> vec3f
//   fn light(i: u32) -> Light
//   fn scene(p: vec3f) -> Surface
//   fn paint(g: Layers, p: vec2f) -> vec3f      the colour of a pixel, from all its layers
//   fn ink(colour: vec3f, p: vec2f) -> vec3f    drawn over that, looking at pixels around it
use frame;
use fullscreen;
use colour;
use sdf;
use paint;

const PI = 3.14159265359;
const FAR = 100.0;  // where the sky starts
const STEPS = 200;  // at most, per ray
const SURFACES = 10; // at most, that a ray goes through

struct Camera {
    eye: vec3f,
    focus: vec3f,   // looks at this
    zoom: f32,      // 2 sees 53° across
}

struct Sun {
    towards: vec3f,
    colour: vec3f,  // light on a surface that faces it
    size: f32,      // radius in radians: how soft the shadows get. The real one is 0.005
}

// A glowing sphere, or a tube from a to b. One number says how bright it looks, how much it
// lights the scene and how much it glows in the fog.
struct Light {
    a: vec3f,
    b: vec3f,
    radius: f32,
    colour: vec3f,  // radiance: around 1 is as bright as white paper, a lamp is 10 or more
}

// ---- Surfaces: a distance and what is there ----

struct Surface {
    distance: f32,
    colour: vec3f,
    roughness: f32, // 0 is a mirror, 1 is chalk
    metal: f32,     // 0 or 1
    emission: vec3f, // looks bright, but lights nothing: for that, make it a Light
    depth: f32,     // how far light gets in; 0 is opaque
    index: f32,     // of refraction, for glass; else 0
    id: f32,        // for `paint` and `ink`: 0, or what `tag` made it
}

fn surface(distance: f32, colour: vec3f, roughness: f32, metal: f32) -> Surface {
    return Surface(distance, colour, roughness, metal, vec3f(0.0), 0.0, 0.0, 0.0);
}

// Wax, skin, leaves, marble: light scatters inside and comes out elsewhere. A white sheet of
// thickness `depth` lets half of it through.
fn translucent(distance: f32, colour: vec3f, roughness: f32, depth: f32) -> Surface {
    return Surface(distance, colour, roughness, 0.0, vec3f(0.0), depth, 0.0, 0.0);
}

// Clear, and bends light: `index` is 1.33 for water, 1.5 for glass, 2.4 for diamond. White
// light is `colour` after going `depth` through it. To put something inside, carve room for it.
fn glass(distance: f32, colour: vec3f, depth: f32, index: f32) -> Surface {
    return Surface(distance, colour, 0.0, 0.0, vec3f(0.0), depth, index, 0.0);
}

// Give it a number, 1 or more, to paint it or outline it by.
fn tag(s: Surface, id: f32) -> Surface {
    var tagged = s;
    tagged.id = id;
    return tagged;
}

fn is_glass(s: Surface) -> bool {
    return s.index >= 1.0;
}

// Both.
fn join(a: Surface, b: Surface) -> Surface {
    if (a.distance < b.distance) { return a; }
    return b;
}

// Both, melted together over about `k`, their materials too. Melt glass only with glass.
fn melt(a: Surface, b: Surface, k: f32) -> Surface {
    let t = clamp(0.5 + 0.5 * (a.distance - b.distance) / k, 0.0, 1.0);
    return Surface(
        mix(a.distance, b.distance, t) - k * t * (1.0 - t),
        mix(a.colour, b.colour, t),
        mix(a.roughness, b.roughness, t),
        mix(a.metal, b.metal, t),
        mix(a.emission, b.emission, t),
        mix(a.depth, b.depth, t),
        mix(a.index, b.index, t),
        select(a.id, b.id, t > 0.5),
    );
}

// a, without the shape at distance `d`.
fn carve(a: Surface, d: f32) -> Surface {
    var cut = a;
    cut.distance = max(a.distance, -d);
    return cut;
}

fn normal(p: vec3f, reach: f32) -> vec3f {
    let e = vec2f(1.0, -1.0) * reach;
    return normalize(e.xyy * scene(p + e.xyy).distance + e.yyx * scene(p + e.yyx).distance
                   + e.yxy * scene(p + e.yxy).distance + e.xxx * scene(p + e.xxx).distance);
}

// ---- Shadow, and light through things ----

struct Arrives {
    straight: vec3f, // from the light itself
    broad: vec3f,    // through a broad cone, for translucent surfaces
}

// How much of a light `size` radians in radius arrives at p, up to `far` away. `soft` when p is
// on something translucent; else `broad` isn't worked out.
//
// Opaque things: a ray to its middle that misses them all by more than the light is wide sees
// all of it; one that goes just as deep inside sees none.
// https://iquilezles.org/articles/rmshadows/
//
// Translucent things: adds up how much of the cone they fill on the way.
fn arrives(p: vec3f, towards: vec3f, size: f32, far: f32, soft: bool) -> Arrives {
    let widths = vec2f(size, select(size, max(size, BROAD), soft));
    var seen = 1.0;
    var thick = vec2f(0.0);   // through translucent things, in depths, for both cones
    var tint = vec3f(0.0);
    var clear = vec3f(1.0);   // through glass
    var beside = 1.0;         // `seen`, for glass
    var length_in = 0.0;
    var deepest = 0.0;
    var last = 0.0;           // the previous distance, and how much was filled there
    var last_filled = vec2f(0.0);
    var step = 0.01;
    var t = step;
    for (var i = 0; i < STEPS && t < far + 0.005 && seen > -1.0 && thick.x < 12.0; i++) {
        let s = scene(p + t * towards);
        let d = s.distance;
        var filled = vec2f(0.0);
        if (s.depth <= 0.0) {
            seen = min(seen, d / (size * t));
        } else if (is_glass(s)) {
            beside = min(beside, d / (size * t));
            // The part of the last step that was inside.
            let inside = step * (max(-d, 0.0) + max(-last, 0.0)) / max(abs(d) + abs(last), 1e-6);
            clear *= pow(s.colour, vec3f(inside / s.depth));
            length_in += inside;
            deepest = max(deepest, -d);
        } else {
            filled = clamp(0.5 - 0.5 * d / (widths * t), vec2f(0.0), vec2f(1.0));
            let more = 0.5 * (filled + last_filled) * step / s.depth;
            thick += more;
            tint += (more.x + more.y) * s.colour;
        }
        last = d;
        last_filled = filled;
        // As far as nothing can come into the cone; or in it, small steps next to how wide it
        // is there, and smaller ones through things, to add them up smoothly.
        let free = (d - widths.y * t) / (1.0 + widths.y);
        let near = clamp(select(1.0, 0.3, s.depth > 0.0) * abs(d), 0.01 + 0.3 * size * t, 0.5 + 0.2 * t);
        // The last one ends at the light, which may be inside something.
        step = min(max(free, near), max(far - t, 0.01));
        t += step;
    }
    // Glass bends light away where it enters at an angle, and the shadow gets a dark rim. For a
    // ball or a sheet, twice the greatest depth over the length goes from 1 (straight) to 0.
    // It doesn't focus: no caustics.
    let straight = min(2.0 * deepest / max(length_in, 1e-4), 1.0);
    let glassy = mix(clear * straight, vec3f(1.0), smoothstep(-1.0, 1.0, beside));
    let open = smoothstep(-1.0, 1.0, seen) * glassy;
    let colour = tint / max(thick.x + thick.y, 1e-6);
    return Arrives(open * layer(colour, thick.x), open * layer(colour, thick.y));
}

// ---- Translucent: Kubelka and Munk's layers ----

// Scattering in a layer, summed over all bounces (Kubelka 1948): how much light gets through
// one that is `thick` depths, and looks `colour` when it is endlessly thick.
fn layer(colour: vec3f, thick: f32) -> vec3f {
    let c = clamp(colour, vec3f(0.01), vec3f(0.999));
    let a = 0.5 * (1.0 / c + c);
    let b = 0.5 * (1.0 / c - c);
    let x = min(b * thick, vec3f(40.0));
    return b / (a * sinh(x) + b * cosh(x));
}

// How much a layer reflects, given how much gets through: thin things are darker.
fn layer_colour(colour: vec3f, passes: vec3f) -> vec3f {
    let c = clamp(colour, vec3f(0.01), vec3f(0.999));
    let a = 0.5 * (1.0 / c + c);
    return a - sqrt(max(a * a - 1.0 + passes * passes, vec3f(0.0)));
}

// Real things aren't endless layers. Light comes from all around the back, so we look at it
// through a broad cone; and some leaks out at the sides. Fitted to a random walk of light in
// balls and sheets.
const BROAD = 0.5; // tangent of the cone's half angle
const LEAK = 0.8;

// The part of the light from direction l that gets out at a normal n.
fn backlight(n: vec3f, l: vec3f) -> f32 {
    let away = 0.5 - 0.5 * dot(n, l);
    return LEAK * away * away;
}

// ---- Material: diffuse under a GGX gloss ----

// The gloss: BRDF · cos(n, l). `alpha` is roughness squared.
fn gloss(n: vec3f, v: vec3f, l: vec3f, alpha: f32, head_on: vec3f) -> vec3f {
    let nl = dot(n, l);
    if (nl <= 0.0) { return vec3f(0.0); }
    let nv = max(dot(n, v), 1e-3);
    let h = normalize(v + l);
    let nh = dot(n, h);
    let a2 = alpha * alpha;
    let k = nh * nh * (a2 - 1.0) + 1.0;
    let facets = a2 / (PI * k * k);
    let seen = 0.5 / (nl * sqrt(nv * nv * (1.0 - a2) + a2) + nv * sqrt(nl * nl * (1.0 - a2) + a2));
    let fresnel = head_on + (1.0 - head_on) * pow(1.0 - max(dot(v, h), 0.0), 5.0);
    return fresnel * facets * seen * nl;
}

// The gloss over a whole sky of light (Karis 2014, "Physically Based Shading on Mobile").
fn gloss_sky(nv: f32, roughness: f32, head_on: vec3f) -> vec3f {
    let r = roughness * vec4f(-1.0, -0.0275, -0.572, 0.022) + vec4f(1.0, 0.0425, 1.04, -0.04);
    let a = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
    return head_on * (r.z - 1.04 * a) + r.w + 1.04 * a;
}

// How much a surface reflects head-on.
fn reflects(s: Surface) -> vec3f {
    let bend = (s.index - 1.0) / (s.index + 1.0);
    return mix(vec3f(select(0.04, bend * bend, is_glass(s))), s.colour, s.metal);
}

struct Shaded {
    diffuse: vec3f,
    gloss: vec3f,
    direct: f32,   // from the sun and the lights, and if nothing were in the way
    possible: f32,
}

fn brightness(c: vec3f) -> f32 {
    return dot(c, vec3f(0.2126, 0.7152, 0.0722));
}

// The light that leaves p towards v.
fn shade(p: vec3f, v: vec3f, n: vec3f, s: Surface) -> Shaded {
    let soft = s.depth > 0.0 && !is_glass(s);
    var diffuse = s.colour * (1.0 - s.metal);
    let head_on = reflects(s);
    let alpha = max(s.roughness * s.roughness, 0.002);
    let mirror = reflect(-v, n);
    let start = p + 0.002 * n;

    var sum = Shaded(vec3f(0.0), s.emission, 0.0, 0.0);
    if (is_glass(s)) {
        diffuse = vec3f(0.0);
    } else if (soft) {
        let behind = arrives(p, -n, BROAD, FAR, true).broad;
        diffuse = layer_colour(s.colour, behind);
        sum.diffuse += LEAK * behind * sky(-n);
    }
    sum.diffuse += diffuse * sky(n);
    sum.gloss += gloss_sky(max(dot(n, v), 0.0), s.roughness, head_on) * mix(sky(mirror), sky(n), s.roughness);

    let sun = sun();
    let towards = normalize(sun.towards);
    if (any(sun.colour > vec3f(0.0)) && (soft || dot(n, towards) > 0.0)) {
        let light = arrives(start, towards, sun.size, FAR, soft);
        let arriving = sun.colour * max(dot(n, towards), 0.0);
        sum.diffuse += arriving * light.straight * diffuse;
        // The gloss shows a sun of this size.
        sum.gloss += sun.colour * light.straight
                   * PI * gloss(n, v, towards, min(alpha + 0.5 * sun.size, 1.0), head_on);
        if (soft) { sum.diffuse += sun.colour * light.broad * backlight(n, towards); }
        sum.direct += brightness(arriving * light.straight);
        sum.possible += brightness(arriving);
    }

    for (var i = 0u; i < LIGHTS; i++) {
        let one = shade_light(start, v, n, mirror, lights[i], diffuse, head_on, alpha, soft);
        sum.diffuse += one.diffuse;
        sum.gloss += one.gloss;
        sum.direct += one.direct;
        sum.possible += one.possible;
    }
    return sum;
}

fn shade_light(p: vec3f, v: vec3f, n: vec3f, mirror: vec3f, light: Light, diffuse: vec3f, head_on: vec3f, alpha: f32, soft: bool) -> Shaded {
    let a = light.a - p;
    let b = light.b - p;
    let la = length(a);
    let lb = length(b);

    // Inverse-square light, summed from a to b, is (a/|a| + b/|b|) / (|a||b| + a·b) per unit
    // of length. It arrives from the point that divides the tube as |a| to |b|. The round ends
    // count as a ball at the nearest point. A ball is right to 1%; next to a tube this is up
    // to a third too bright.
    let middle = mix(a, b, la / (la + lb));
    let d = length(middle);
    let l = middle / d;
    let half = 0.5 * length(cross(b - a, l));
    let side = 4.0 * light.radius * half; // as seen from p
    let ends = PI * light.radius * light.radius;
    let area = side + ends;
    let ab = b - a;
    let near = a + clamp(-dot(a, ab) / max(dot(ab, ab), 1e-9), 0.0, 1.0) * ab;
    let arriving = side * dot(n, a / la + b / lb) / max(la * lb + dot(a, b), 1e-6)
                 + ends * dot(n, near) / pow(length(near), 3.0);

    // The gloss mirrors the point of the light nearest to the mirrored ray, blurred by the size
    // of the light (Karis 2013, "Real Shading in Unreal Engine 4"). On a mirror this is
    // the light itself.
    let along = dot(mirror, ab);
    let t = clamp((dot(mirror, a) * along - dot(a, ab)) / max(dot(ab, ab) - along * along, 1e-6), 0.0, 1.0);
    let line = a + t * ab;
    let across = dot(line, mirror) * mirror - line;
    let point = line + across * min(light.radius / max(length(across), 1e-6), 1.0);
    let wide = 0.5 / d * vec2f(light.radius, light.radius + half);
    let spread = alpha * alpha / ((alpha + wide.x) * (alpha + wide.y));
    let shine = gloss(n, v, normalize(point), alpha, head_on) * spread * area / (d * d);

    let faded = light.colour * exp(-FOG * d);
    let size = sqrt(area / PI) / d;
    let front = faded * max(arriving, 0.0) / PI;
    let back = faded * select(0.0, area / (PI * d * d) * backlight(n, l), soft);
    if (all(front * diffuse + faded * shine + back < vec3f(0.0005))) {
        return Shaded(vec3f(0.0), vec3f(0.0), 0.0, 0.0);
    }
    let seen = arrives(p, l, size, d - light.radius, soft);
    return Shaded(
        front * diffuse * seen.straight + back * seen.broad,
        faded * shine * seen.straight,
        brightness(front * seen.straight),
        brightness(front),
    );
}

// ---- Fog: the same everywhere ----

// What a light adds along the ray, up to `end`, by lighting the fog. For a point at distance h
// from the ray, inverse-square light sums to an angle / h; summing 1 / h over a tube gives
// asinh. It takes the angle, and how much the fog fades, at the nearest point of the tube, and
// ignores shadows. Within about 25% of the real thing.
fn glow(eye: vec3f, ray: vec3f, end: f32, light: Light) -> vec3f {
    let ab = light.b - light.a;
    let len = length(ab);
    let u = ab / max(len, 1e-6);
    // Seen along the ray, the tube is a line in a plane.
    let a = light.a - eye;
    let a2 = a - dot(a, ray) * ray;
    let u2 = u - dot(u, ray) * ray;
    let tilt = max(length(u2), 1e-3);
    let foot = -dot(a2, u2) / (tilt * tilt); // the point of the line nearest to the ray
    let h_line = max(length(a2 + foot * u2), light.radius);
    let line = (asinh(tilt * (len - foot) / h_line) + asinh(tilt * foot / h_line)) / tilt;

    let nearest = clamp(foot, 0.0, len);
    let h = max(length(a2 + nearest * u2), light.radius);
    let t = dot(a + nearest * u, ray);
    let angle = atan((end - t) / h) + atan(t / h);

    // A tube sends less light towards its ends: 0.7 on average.
    let sent = 0.7 * 2.0 * light.radius * line + PI * light.radius * light.radius / h;
    let fade = exp(-FOG * (clamp(t, 0.0, end) + h));
    return light.colour * FOG / (4.0 * PI) * sent * angle * fade;
}

// ---- The picture ----

var<private> lights: array<Light, max(LIGHTS, 1u)>;

// How deep a ray goes into something before it counts as a hit, after a distance t: up to a
// quarter of a pixel. So it can
// start on a surface, and where something touches glass it ends up in that thing.
fn tolerance(t: f32) -> f32 {
    let pixel = 2.0 / (min(frame.size.x, frame.size.y) * camera().zoom);
    return 0.0002 + 0.25 * pixel * t;
}

// How far a ray goes from `eye` until it hits something, or leaves the glass it is `inside`.
// `before` is how far the light went before `eye`.
fn march(eye: vec3f, ray: vec3f, before: f32, inside: bool) -> f32 {
    var t = 0.0;
    for (var i = 0; i < STEPS && t < FAR; i++) {
        let p = eye + t * ray;
        let s = scene(p);
        var d = min(s.distance, lamp(p).distance);
        if (inside) {
            if (!is_glass(s)) { return t; } // something touches the glass
            d = -s.distance;
        }
        let deep = tolerance(before + t);
        if (d < -deep) { return t; }
        t += d + 2.0 * deep;
    }
    return FAR;
}

// The nearest light, as a thing to see.
fn lamp(p: vec3f) -> Surface {
    var nearest = surface(FAR, vec3f(0.0), 0.0, 0.0);
    for (var k = 0u; k < LIGHTS; k++) {
        let d = capsule(p, lights[k].a, lights[k].b, lights[k].radius);
        if (d < nearest.distance) {
            nearest.distance = d;
            nearest.emission = lights[k].colour;
        }
    }
    return nearest;
}

// All there is to know about a pixel. `natural` in paint.wgsl puts it together as it really looks.
struct Layers {
    position: vec3f,
    normal: vec3f,
    depth: f32,      // the distance to it; FAR for the sky
    id: f32,         // 0, or its `tag`; -1 for the lights and the sky
    ray: vec3f,      // from the camera to it
    albedo: vec3f,   // its colour
    roughness: f32,
    metal: f32,
    light: vec3f,    // diffuse, shadows included: albedo * light + gloss is how it looks
    shadow: f32,     // how much of the sun and lights gets here: 1 all, 0 in shadow or facing away
    gloss: vec3f,    // reflections and emission, and what is seen through glass
    clear: f32,      // how much of it the fog leaves
    fog: vec3f,      // what the fog adds, and the glow of the lights in it
}

fn trace(camera: vec3f, towards: vec3f) -> Layers {
    var g: Layers;            // of the first thing the ray meets
    var light = vec3f(0.0);   // from further on, through glass
    var through = vec3f(1.0); // what is left of that

    var eye = camera;
    var ray = towards;
    var before = 0.0;
    var inside = false;
    var medium = surface(0.0, vec3f(0.0), 0.0, 0.0);

    for (var i = 0; i < SURFACES; i++) {
        let t = march(eye, ray, before, inside);
        var p = eye + t * ray;
        let s = scene(p);
        let n = normal(p, 0.5 * tolerance(before + t));

        if (inside) {
            through *= pow(medium.colour, vec3f(t / medium.depth));
        }
        if (inside && is_glass(s) && t < FAR) {
            let out = refract(ray, -n, medium.index);
            inside = all(out == vec3f(0.0));
            ray = select(out, reflect(ray, -n), inside);
            eye = p - s.distance * n;
            before += t;
            continue;
        }

        // The fog takes light away, and scatters the sky's in: far away, everything turns into
        // sky.
        let clear = select(exp(-FOG * t), 1.0, inside);
        var fog = sky(ray) * (1.0 - clear);
        if (!inside) {
            for (var k = 0u; k < LIGHTS; k++) {
                fog += glow(eye, ray, t, lights[k]);
            }
        }

        let lamp = lamp(p);
        let shines = t >= FAR || lamp.distance < s.distance; // the sky or a light
        var shaded = Shaded(vec3f(0.0), sky(ray), 0.0, 0.0);
        if (shines) {
            if (t < FAR) { shaded.gloss = lamp.emission; }
        } else {
            p -= s.distance * n;
            shaded = shade(p, -ray, n, s);
        }

        if (i == 0) {
            g.position = p;
            g.normal = -ray;
            g.depth = t;
            g.id = -1.0;
            g.ray = ray;
            g.gloss = shaded.gloss;
            g.clear = clear;
            g.fog = fog;
            if (!shines) {
                g.normal = n;
                g.id = s.id;
                g.albedo = s.colour;
                g.roughness = s.roughness;
                g.metal = s.metal;
                g.light = shaded.diffuse / max(s.colour, vec3f(0.001));
                g.shadow = shaded.direct / max(shaded.possible, 1e-6);
            }
        } else {
            light += through * ((shaded.diffuse + shaded.gloss) * clear + fog);
            through *= clear;
        }
        if (shines || !is_glass(s)) {
            through = vec3f(0.0);
            break;
        }

        through *= 1.0 - gloss_sky(max(dot(n, -ray), 0.0), s.roughness, reflects(s));
        ray = refract(ray, n, 1.0 / s.index);
        eye = p;
        before += t;
        inside = true;
        medium = s;
    }
    g.gloss += light + through * sky(ray);
    return g;
}

fn look(position: vec2f) -> Layers {
    for (var i = 0u; i < LIGHTS; i++) {
        lights[i] = light(i);
    }
    let camera = camera();
    let forward = normalize(camera.focus - camera.eye);
    let right = normalize(cross(forward, vec3f(0.0, 1.0, 0.0)));
    let up = cross(right, forward);
    let uv = centred(position);
    return trace(camera.eye, normalize(uv.x * right + uv.y * up + camera.zoom * forward));
}

// A place in the picture in pixels of a 1080 wide one, so that dots and lines are as large in a
// smaller, live picture.
fn on_paper(position: vec2f) -> vec2f {
    return position * 1080.0 / min(frame.size.x, frame.size.y);
}

// ---- First pass: one ray per pixel, painted ----

struct Painted {
    @location(0) colour: vec4f,
    @location(1) shape: vec4f, // for `ink`: see `Pixel`
}

@fragment
fn first_pass(@builtin(position) position: vec4f) -> Painted {
    let g = look(position.xy);
    // The normal is 1 long, so its length can carry the id.
    return Painted(vec4f(paint(g, on_paper(position.xy)), 1.0), vec4f(g.normal * (2.0 + g.id), g.depth));
}

// ---- Second pass: more rays where a pixel differs from its neighbours, then ink ----

const RAYS = 5;        // for a pixel on an edge, the first one included
const CONTRAST = 0.05; // what counts as an edge, of 1

@group(0) @binding(1) var painted: texture_2d<f32>;
@group(0) @binding(2) var shapes: texture_2d<f32>;

fn within(pixel: vec2i) -> vec2i {
    return clamp(pixel, vec2i(0), vec2i(frame.size) - 1);
}

// What `ink` can see of any pixel.
struct Pixel {
    normal: vec3f,
    depth: f32,
    id: f32,
}

fn pixel_at(p: vec2f) -> Pixel {
    let shape = textureLoad(shapes, within(vec2i(p * min(frame.size.x, frame.size.y) / 1080.0)), 0);
    let size = length(shape.xyz);
    return Pixel(shape.xyz / size, shape.w, round(size) - 2.0);
}

fn colour_at(p: vec2f) -> vec3f {
    return textureLoad(painted, within(vec2i(p * min(frame.size.x, frame.size.y) / 1080.0)), 0).rgb;
}

// Whatever makes the edge: an outline, a pattern, a shadow, something behind glass. The rays are
// the same every frame, so nothing shimmers. They are averaged after `paint`, as mixed layers
// would be of nothing that exists.
@fragment
fn second_pass(@builtin(position) position: vec4f) -> @location(0) vec4f {
    _ = shapes; // bound, also when `ink` doesn't look at it
    let pixel = vec2i(position.xy);
    var sum = textureLoad(painted, pixel, 0).rgb;
    var low = sqrt(sum);
    var high = low;
    for (var i = 0; i < 9; i++) {
        let c = sqrt(textureLoad(painted, within(pixel + vec2i(i % 3, i / 3) - 1), 0).rgb);
        low = min(low, c);
        high = max(high, c);
    }
    if (any(high - low >= vec3f(CONTRAST))) {
        for (var i = 1; i < RAYS; i++) {
            // Spread evenly over the pixel; the first went through the middle.
            // http://extremelearning.com.au/unreasonable-effectiveness-of-quasirandom-sequences/
            let point = position.xy + fract(0.5 + f32(i) * vec2f(0.7548777, 0.5698403)) - 0.5;
            sum += paint(look(point), on_paper(point));
        }
        sum /= f32(RAYS);
    }
    return vec4f(ink(sum, on_paper(position.xy)), 1.0);
}

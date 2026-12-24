// Renders a day: marches its SDF and shades it in closed form, without noise. `use render;`
// and define (see days/00.wgsl):
//
//   const LOOP: f32      seconds of the loop
//   const FOG: f32       how much light the air scatters away, per unit of distance
//   const LIGHTS: u32    how many lights there are
//   const SHADOWS: bool  whether things cast shadows; without is faster
//   struct SceneState    what to remember from picture to picture; it starts as zeros
//
//   fn update_scene() -> SceneState     the next state, before every picture
//   fn camera() -> Camera
//   fn sun() -> Sun
//   fn sky(ray: vec3f) -> vec3f
//   fn scene(p: vec3f) -> Surface            the things
//   fn lights(p: vec3f, i: u32) -> Light     light 0, 1, ...
//   fn paint() -> vec3f                      the colour of a pixel
//
// Globals to read, in capitals:
//
//   FRAME          the time, the pointer and so on: see frame.wgsl
//   SCENE_STATE    the SceneState
//   SURFACE        what is at this pixel, in `paint`, or under the pointer, in `update_scene`
//
// And in `paint`: surface_at(pixel), what is at another one.
use frame;
use fullscreen;
use colour;
use sdf;
use paint;

const PI = 3.14159265359;
const FAR = 100.0;  // where the sky starts
const STEPS = 200;  // at most, per ray
const LAYERS = 10;  // at most, that a ray goes through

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

// Any shape can be a light. It lights as a ball of radius `size` would at its nearest point.
struct Light {
    distance: f32,
    size: f32,
    colour: vec3f,  // how bright it looks: 1 is white paper, a lamp is 10 or more
}

// ---- Surfaces: a distance and what is there ----

struct Surface {
    distance: f32,
    colour: vec3f,
    roughness: f32, // 0 is a mirror, 1 is chalk
    metal: f32,     // 0 or 1
    emission: vec3f, // looks bright, but lights nothing: for that, put it in `lights`
    depth: f32,     // how far light gets in; 0 is opaque
    index: f32,     // of refraction, for glass; else 0
    id: f32,        // 0, or what `tag` made it; -1 for lights and the sky
}

// What the camera sees of it.
struct Visible {
    pixel: vec2f,   // where in the picture, of 1080 x 1080, from the top left
    position: vec3f,
    distance: f32,  // from the camera; FAR for the sky
    normal: vec3f,
    ray: vec3f,     // from the camera to it
    id: f32,
    colour: vec3f,  // how it really looks, with all light and fog
    gloss: vec3f,   // of that: reflections and emission, and what is seen through glass
    shadow: f32,    // how much of the sun and lights gets here: 1 all, 0 in shadow or facing away
}

// What is at this pixel, for `paint`, or under the pointer, for `update_scene`. Empty elsewhere.
var<private> SURFACE: Visible;

fn mat_surface(distance: f32, colour: vec3f, roughness: f32, metal: f32) -> Surface {
    var s: Surface;
    s.distance = distance;
    s.colour = colour;
    s.roughness = roughness;
    s.metal = metal;
    return s;
}

// Wax, skin, leaves, marble: light scatters inside and comes out elsewhere. A white sheet of
// thickness `depth` lets half of it through.
fn mat_translucent(distance: f32, colour: vec3f, roughness: f32, depth: f32) -> Surface {
    var s = mat_surface(distance, colour, roughness, 0.0);
    s.depth = depth;
    return s;
}

// Clear, and bends light: `index` is 1.33 for water, 1.5 for glass, 2.4 for diamond. White
// light is `colour` after going `depth` through it. To put something inside, cut room for it.
fn mat_glass(distance: f32, colour: vec3f, depth: f32, index: f32) -> Surface {
    var s = mat_translucent(distance, colour, 0.0, depth);
    s.index = index;
    return s;
}

// Give it a number, 1 or more, to paint it by.
fn tag(s: Surface, id: f32) -> Surface {
    var tagged = s;
    if (s.id >= 0.0) { tagged.id = id; }
    return tagged;
}

fn is_glass(s: Surface) -> bool {
    return s.index >= 1.0;
}

// ---- Operations: what to do with two shapes ----

fn op_union(a: Surface, b: Surface) -> Surface {
    if (a.distance < b.distance) { return a; }
    return b;
}

// a, without the shape at distance `d`.
fn op_subtraction(a: Surface, d: f32) -> Surface {
    return at(a, max(a.distance, -d));
}

// a, but only where the shape at distance `d` is too.
fn op_intersection(a: Surface, d: f32) -> Surface {
    return at(a, max(a.distance, d));
}

// Both, but not where they overlap.
fn op_xor(a: Surface, b: Surface) -> Surface {
    return at(op_union(a, b), max(min(a.distance, b.distance), -max(a.distance, b.distance)));
}

// The same, melted together: `k` thicker in between, or thinner. Materials melt too, so melt
// glass only with glass.
fn op_smooth_union(a: Surface, b: Surface, k: f32) -> Surface {
    let t = clamp(0.5 + 0.125 * (a.distance - b.distance) / k, 0.0, 1.0);
    var both = a;
    both.distance = smooth_min(a.distance, b.distance, k);
    both.colour = mix(a.colour, b.colour, t);
    both.roughness = mix(a.roughness, b.roughness, t);
    both.metal = mix(a.metal, b.metal, t);
    both.emission = mix(a.emission, b.emission, t);
    both.depth = mix(a.depth, b.depth, t);
    both.index = mix(a.index, b.index, t);
    both.id = select(a.id, b.id, t > 0.5);
    return both;
}

fn op_smooth_subtraction(a: Surface, d: f32, k: f32) -> Surface {
    return at(a, -smooth_min(-a.distance, d, k));
}

fn op_smooth_intersection(a: Surface, d: f32, k: f32) -> Surface {
    return at(a, -smooth_min(-a.distance, -d, k));
}

fn at(s: Surface, distance: f32) -> Surface {
    var moved = s;
    moved.distance = distance;
    return moved;
}

// What the camera sees: the scene and the lights. Lights cast no shadow, so those use `scene`.
fn seen(p: vec3f) -> Surface {
    var nearest = scene(p);
    for (var i = 0u; i < LIGHTS; i++) {
        let light = lights(p, i);
        if (light.distance < nearest.distance) {
            nearest = mat_surface(light.distance, vec3f(0.0), 1.0, 0.0);
            nearest.emission = light.colour;
            nearest.id = -1.0;
        }
    }
    return nearest;
}

// How the distance changes around p (xyz), and the distance itself (w), from four points. The direction of the change
// is the normal. It is 1 long, but less where a day's distance is less than the real one: in what is
// melted together, or scaled down to be safe.
fn slope(p: vec3f, reach: f32) -> vec4f {
    let e = vec2f(1.0, -1.0);
    let a = seen(p + reach * e.xyy).distance;
    let b = seen(p + reach * e.yyx).distance;
    let c = seen(p + reach * e.yxy).distance;
    let d = seen(p + reach * e.xxx).distance;
    return 0.25 * vec4f((e.xyy * a + e.yyx * b + e.yxy * c + e.xxx * d) / reach, a + b + c + d);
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
    if (!SHADOWS && !soft) { return Arrives(vec3f(1.0), vec3f(1.0)); }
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
fn shade(p: vec3f, v: vec3f, n: vec3f, s: Surface, air: Air) -> Shaded {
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

    let sunlight = sun();
    let towards = normalize(sunlight.towards);
    if (any(sunlight.colour > vec3f(0.0)) && (soft || dot(n, towards) > 0.0)) {
        let far = select(FAR, air.lit, !soft && distance(p, air.centre) < 0.9 * air.size);
        let light = arrives(start, towards, sunlight.size, far, soft);
        let arriving = sunlight.colour * max(dot(n, towards), 0.0);
        sum.diffuse += arriving * light.straight * diffuse;
        // The gloss shows a sun of this size.
        sum.gloss += sunlight.colour * light.straight
                   * PI * gloss(n, v, towards, min(alpha + 0.5 * sunlight.size, 1.0), head_on);
        if (soft) { sum.diffuse += sunlight.colour * light.broad * backlight(n, towards); }
        sum.direct += brightness(arriving * light.straight);
        sum.possible += brightness(arriving);
    }

    for (var i = 0u; i < LIGHTS; i++) {
        let one = shade_light(start, v, n, mirror, i, diffuse, head_on, alpha, soft);
        sum.diffuse += one.diffuse;
        sum.gloss += one.gloss;
        sum.direct += one.direct;
        sum.possible += one.possible;
    }
    return sum;
}

// The direction of the nearest point of light i.
fn towards_light(p: vec3f, i: u32) -> vec3f {
    let e = vec2f(1.0, -1.0) * 0.001;
    return -normalize(e.xyy * lights(p + e.xyy, i).distance + e.yyx * lights(p + e.yyx, i).distance
                    + e.yxy * lights(p + e.yxy, i).distance + e.xxx * lights(p + e.xxx, i).distance);
}

// How far along a ray, up to `end`, it passes nearest to light i: goes to the point beside the
// nearest point of the light, a few times.
fn passes(eye: vec3f, ray: vec3f, end: f32, i: u32) -> f32 {
    var t = min(1.5 * lights(eye, i).distance, end); // from behind it: a ring looks best so
    for (var k = 0; k < 5; k++) {
        let a = lights(eye + (t - 0.01) * ray, i).distance;
        let b = lights(eye + (t + 0.01) * ray, i).distance;
        t = clamp(t - a * (b - a) / 0.02, 0.0, end);
    }
    return t;
}

fn shade_light(p: vec3f, v: vec3f, n: vec3f, mirror: vec3f, i: u32, diffuse: vec3f, head_on: vec3f, alpha: f32, soft: bool) -> Shaded {
    let light = lights(p, i);
    let l = towards_light(p, i);
    let size = light.size / (light.distance + light.size); // as seen from p
    let arriving = light.colour * size * size * exp(-FOG * light.distance);
    let front = arriving * max(dot(n, l), 0.0);
    let back = arriving * select(0.0, backlight(n, l), soft);

    // The gloss: as bright as it gets where the mirrored ray hits the light, and less the more it
    // misses. Not by where the light is: that jumps in the middle of a ring. A large light is
    // blurred less (Karis 2013, "Real Shading in Unreal Engine 4").
    let t = passes(p, mirror, 2.0 * light.distance + 1.0, i);
    let low = sqrt(max(dot(n, v), 0.05)); // at a low angle the gloss gets narrower
    let miss = 0.5 * max(lights(p + t * mirror, i).distance, 0.0) / max(t * low, 1e-3);
    let lobe = alpha * alpha / (alpha * alpha + miss * miss);
    let blur = alpha / (alpha + 0.5 * size);
    let shine = gloss(n, v, mirror, alpha, head_on) * PI * lobe * lobe * blur * blur;

    if (all(front * diffuse + arriving * shine + back < vec3f(0.0005))) {
        return Shaded(vec3f(0.0), vec3f(0.0), 0.0, 0.0);
    }
    let light_in = arrives(p, l, size, light.distance, soft);
    return Shaded(
        front * diffuse * light_in.straight + back * light_in.broad,
        arriving * shine * light_in.straight,
        brightness(front * light_in.straight),
        brightness(front),
    );
}

// ---- Fog: the same everywhere ----

// What light i adds along the ray, up to `end`, by lighting the fog: the light of a ball that is h
// away from the ray, summed along it. It ignores shadows.
fn glow(eye: vec3f, ray: vec3f, end: f32, i: u32) -> vec3f {
    let t = passes(eye, ray, end, i);
    let light = lights(eye + t * ray, i);
    let h = max(light.distance, 0.0) + light.size;
    let angle = atan((end - t) / h) + atan(t / h);
    return light.colour * FOG / 4.0 * light.size * light.size / h * angle * exp(-FOG * (t + h));
}

// ---- The picture ----

// How deep a ray goes into something before it counts as a hit, after a distance t: up to a
// quarter of a pixel. So it can
// start on a surface, and where something touches glass it ends up in that thing.
fn tolerance(t: f32) -> f32 {
    let pixel = 2.0 / (min(FRAME.size.x, FRAME.size.y) * camera().zoom);
    return 0.0002 + 0.25 * pixel * t;
}

struct Hit {
    surface: f32, // how far the surface is, or FAR
    inside: f32,  // and a point just inside, to see what it is
}

// How far a ray goes from `eye` until it hits something, or leaves the glass it is `inside`.
// Up to `start` there is only air. `before` is how far the light went before `eye`.
fn march(eye: vec3f, ray: vec3f, start: f32, before: f32, inside: bool) -> Hit {
    var t = start;
    var last = 0.0; // the previous distance
    var step = 0.0;
    for (var i = 0; i < STEPS && t < FAR; i++) {
        let s = seen(eye + t * ray);
        var d = s.distance;
        if (inside) {
            if (!is_glass(s)) { return Hit(t, t); } // something touches the glass
            d = -s.distance;
        }
        let deep = tolerance(before + t);
        // The surface is where a line through the last two distances is 0. That also holds when a day's
        // distance is less than the real one.
        if (d < -deep) { return Hit(t + step * d / max(last - d, 0.02 * step + 1e-9), t); }
        last = d;
        step = d + 2.0 * deep;
        t += step;
    }
    return Hit(FAR, FAR);
}

fn trace(camera: vec3f, towards: vec3f, air: Air) -> Visible {
    var g: Visible;           // the first thing the ray meets
    var first: vec4f;         // the fog before it: what that adds, and leaves
    var light = vec3f(0.0);   // from further on, through glass
    var through = vec3f(1.0); // what is left of that

    var eye = camera;
    var ray = towards;
    var before = 0.0;
    var inside = false;
    var medium = mat_surface(0.0, vec3f(0.0), 0.0, 0.0);

    for (var i = 0; i < LAYERS; i++) {
        let hit = march(eye, ray, select(0.0, air.start, i == 0), before, inside);
        let t = hit.surface;
        var p = eye + t * ray;
        let s = seen(eye + hit.inside * ray);
        let change = slope(p, 0.5 * tolerance(before + t));
        let n = normalize(change.xyz);
        p -= change.w / max(length(change.xyz), 0.1) * n; // the last bit: onto the surface

        if (inside) {
            through *= pow(medium.colour, vec3f(t / medium.depth));
        }
        if (inside && is_glass(s) && t < FAR) {
            let out = refract(ray, -n, medium.index);
            inside = all(out == vec3f(0.0));
            ray = select(out, reflect(ray, -n), inside);
            eye = p;
            before += t;
            continue;
        }

        // The fog takes light away, and scatters the sky's in: far away, everything turns into
        // sky.
        let clear = select(exp(-FOG * t), 1.0, inside);
        var fog = sky(ray) * (1.0 - clear);
        if (!inside) {
            for (var k = 0u; k < LIGHTS; k++) {
                fog += glow(eye, ray, t, k);
            }
        }

        let shines = t >= FAR || s.id < 0.0; // the sky or a light
        var shaded = Shaded(vec3f(0.0), select(s.emission, sky(ray), t >= FAR), 0.0, 0.0);
        if (!shines) {
            shaded = shade(p, -ray, n, s, air);
        }

        if (i == 0) {
            first = vec4f(fog, clear);
            // Where the ray itself meets it, as p is moved along the normal.
            let along = dot(p - camera, n) / min(dot(ray, n), -0.05);
            g.distance = select(clamp(along, t - 0.01 * t, t + 0.01 * t), FAR, t >= FAR);
            g.position = camera + g.distance * ray;
            g.normal = select(n, -ray, t >= FAR);
            g.ray = ray;
            g.id = select(s.id, -1.0, shines);
            g.colour = shaded.diffuse;
            g.gloss = shaded.gloss;
            g.shadow = shaded.direct / max(shaded.possible, 1e-6);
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
    g.colour = (g.colour + g.gloss) * first.w + first.rgb;
    return g;
}

// The ray through a pixel.
fn ray_at(position: vec2f) -> vec3f {
    let view = camera();
    let forward = normalize(view.focus - view.eye);
    let right = normalize(cross(forward, vec3f(0.0, 1.0, 0.0)));
    let up = cross(right, forward);
    let uv = centred(position);
    return normalize(uv.x * right + uv.y * up + view.zoom * forward);
}

// What is at a pixel of the picture.
fn look(position: vec2f, air: Air) -> Visible {
    var s = trace(camera().eye, ray_at(position), air);
    s.pixel = on_paper(position);
    return s;
}

// A place in the picture in pixels of a 1080 wide one, so that dots and lines are as large in a
// smaller, live picture.
fn on_paper(position: vec2f) -> vec2f {
    return position * 1080.0 / min(FRAME.size.x, FRAME.size.y);
}

// ---- Before every picture: what the scene remembers ----

@group(0) @binding(1) var<storage, read> SCENE_STATE: SceneState; // starts as zeros
@group(0) @binding(2) var<storage, read_write> state_next: SceneState;

@compute @workgroup_size(1)
fn update_pass() {
    _ = &SCENE_STATE; // bound, also when the day doesn't look at it
    SURFACE = look(FRAME.pointer, Air());
    state_next = update_scene();
}

// ---- First pass: where there is only air, for tiles of pixels ----

const TILE = 8.0; // pixels along a side; as in src/scene.rs

// What the rays of a tile needn't find out one by one.
struct Air {
    start: f32,    // up to here all of them go through air
    centre: vec3f, // a ball around what the middle one hits
    size: f32,
    lit: f32,      // further than this from any point in it, nothing is between that and the sun
}

@fragment
fn air_pass(@builtin(position) position: vec4f) -> @location(0) vec4f {
    _ = &SCENE_STATE;
    let ray = ray_at(position.xy * TILE);
    let eye = camera().eye;
    let wide = tile_width();
    // Half of every distance: it may be more than the real one.
    var t = 0.0;
    for (var i = 0; i < STEPS && t < FAR; i++) {
        let free = 0.5 * seen(eye + t * ray).distance - wide * t;
        if (free < 0.0005 * t) { break; }
        t += free / (1.0 + wide);
    }
    let start = 0.998 * t; // 16 bits: never round up
    if (!SHADOWS) { return vec4f(start, 0.0, 0.0, 0.0); }

    // The same towards the sun, for a cone as wide as the ball and the sun together.
    let hit = march(eye, ray, start, 0.0, false).surface;
    let size = BALL * wide * hit;
    let sunlight = sun();
    let towards = normalize(sunlight.towards);
    var lit = size;
    t = size;
    for (var i = 0; i < STEPS && t < FAR && hit < FAR; i++) {
        let free = 0.5 * scene(eye + hit * ray + t * towards).distance - size - sunlight.size * t;
        t += max(free / (1.0 + sunlight.size), 0.1 * t);
        if (free < 0.0) { lit = t; }
    }
    if (t < FAR) { lit = FAR; }
    return vec4f(start, hit, 1.002 * lit, 0.0);
}

const BALL = 3.0; // times as wide as a tile: more, and it also holds surfaces at a low angle

fn tile_width() -> f32 { // at a distance of 1, half of it
    return (0.7072 * TILE + 1.0) * 2.0 / (min(FRAME.size.x, FRAME.size.y) * camera().zoom);
}

@group(0) @binding(2) var tiles: texture_2d<f32>;

fn air_at(position: vec2f) -> Air {
    let tile = floor(position / TILE);
    let found = textureLoad(tiles, vec2i(tile), 0);
    let centre = camera().eye + found.y * ray_at((tile + 0.5) * TILE);
    return Air(found.x, centre, BALL * tile_width() * found.y, found.z);
}

// ---- Second pass: one ray per pixel, and what it sees is stored ----

struct Stored {
    @location(0) colour: vec4f, // and the shadow
    @location(1) gloss: vec4f,  // and what 16 bits leave out of the distance
    @location(2) shape: vec4f,  // the normal, as long as 2 + id, and the distance
}

@fragment
fn look_pass(@builtin(position) position: vec4f) -> Stored {
    _ = &SCENE_STATE;
    let s = look(position.xy, air_at(position.xy));
    let most = vec3f(60000.0); // that fits in 16 bits
    let far = unpack2x16float(pack2x16float(vec2f(s.distance))).x;
    return Stored(vec4f(min(s.colour, most), s.shadow), vec4f(min(s.gloss, most), s.distance - far), vec4f(s.normal * (2.0 + s.id), far));
}

// ---- Third pass: painted ----

@group(0) @binding(3) var colours: texture_2d<f32>;
@group(0) @binding(4) var glosses: texture_2d<f32>;
@group(0) @binding(5) var shapes: texture_2d<f32>;

fn within(pixel: vec2i) -> vec2i {
    return clamp(pixel, vec2i(0), vec2i(FRAME.size) - 1);
}

// What is at another place in the picture, in pixels as `SURFACE.pixel`. At the edge it stops.
fn surface_at(pixel: vec2f) -> Visible {
    let at = within(vec2i(floor(pixel * min(FRAME.size.x, FRAME.size.y) / 1080.0)));
    let colour = textureLoad(colours, at, 0);
    let gloss = textureLoad(glosses, at, 0);
    let shape = textureLoad(shapes, at, 0);
    let far = shape.w + gloss.w;
    let long = length(shape.xyz);
    let middle = vec2f(at) + 0.5;
    let ray = ray_at(middle);
    return Visible(on_paper(middle), camera().eye + far * ray, far, shape.xyz / long, ray, round(long) - 2.0,
        colour.rgb, gloss.rgb, colour.a);
}

@fragment
fn paint_pass(@builtin(position) position: vec4f) -> @location(0) vec4f {
    _ = &SCENE_STATE;
    _ = tiles;
    SURFACE = surface_at(on_paper(position.xy));
    return vec4f(paint(), 1.0);
}

// ---- Fourth pass: more rays where a pixel differs from its neighbours ----

const RAYS = 5;        // for a pixel on an edge, the first one included
const CONTRAST = 0.05; // what counts as an edge, of 1

@group(0) @binding(6) var painted: texture_2d<f32>;

// Whatever makes the edge: an outline, a pattern, a shadow, something behind glass. The rays are
// the same every frame, so nothing shimmers. They are averaged after `paint`, as a mix of
// surfaces would be of nothing that exists.
@fragment
fn smooth_pass(@builtin(position) position: vec4f) -> @location(0) vec4f {
    _ = &SCENE_STATE;
    _ = colours; // bound, also when `paint` only looks at its own pixel
    _ = glosses;
    _ = shapes;
    let pixel = vec2i(position.xy);
    var sum = textureLoad(painted, pixel, 0).rgb;
    // Next to an edge, a pixel isn't halfway between those on either side. In a smooth ramp it is.
    let middle = sqrt(sum);
    var jump = vec3f(0.0);
    for (var i = 0; i < 4; i++) {
        let side = vec2i(i % 3, i / 3) - 1;
        let a = sqrt(textureLoad(painted, within(pixel + side), 0).rgb);
        let b = sqrt(textureLoad(painted, within(pixel - side), 0).rgb);
        jump = max(jump, abs(a + b - 2.0 * middle));
    }
    if (any(jump >= vec3f(CONTRAST))) {
        let air = air_at(position.xy);
        for (var i = 1; i < RAYS; i++) {
            // Spread evenly over the pixel; the first went through the middle.
            // http://extremelearning.com.au/unreasonable-effectiveness-of-quasirandom-sequences/
            let point = position.xy + fract(0.5 + f32(i) * vec2f(0.7548777, 0.5698403)) - 0.5;
            SURFACE = look(point, air);
            sum += paint();
        }
        sum /= f32(RAYS);
    }
    return vec4f(sum, 1.0);
}

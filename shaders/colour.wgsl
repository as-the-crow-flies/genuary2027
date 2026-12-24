// Colour. Everything on the artboard is linear; finish.wgsl encodes sRGB at the end.

// From sRGB (as colour pickers give it) to linear.
fn linear(srgb: vec3f) -> vec3f {
    return select(pow((srgb + 0.055) / 1.055, vec3f(2.4)), srgb / 12.92, srgb <= vec3f(0.04045));
}

// A hex colour, 0xRRGGBB, in linear.
fn hex(rgb: u32) -> vec3f {
    return linear(vec3f(f32((rgb >> 16u) & 255u), f32((rgb >> 8u) & 255u), f32(rgb & 255u)) / 255.0);
}

// Inigo Quilez's cosine palettes: a + b cos(2π(c t + d)). https://iquilezles.org/articles/palettes/
fn palette(t: f32, a: vec3f, b: vec3f, c: vec3f, d: vec3f) -> vec3f {
    return a + b * cos(6.28318530718 * (c * t + d));
}

// Oklab (Björn Ottosson): mix colours here, so the midpoints keep their brightness.
fn to_oklab(c: vec3f) -> vec3f {
    let lms = mat3x3f(
        0.4122214708, 0.2119034982, 0.0883024619,
        0.5363325363, 0.6806995451, 0.2817188376,
        0.0514459929, 0.1073969566, 0.6299787005,
    ) * c;
    let l = sign(lms) * pow(abs(lms), vec3f(1.0 / 3.0));
    return mat3x3f(
        0.2104542553, 1.9779984951, 0.0259040371,
        0.7936177850, -2.4285922050, 0.7827717662,
        -0.0040720468, 0.4505937099, -0.8086757660,
    ) * l;
}

fn from_oklab(lab: vec3f) -> vec3f {
    let l = mat3x3f(
        1.0, 1.0, 1.0,
        0.3963377774, -0.1055613458, -0.0894841775,
        0.2158037573, -0.0638541728, -1.2914855480,
    ) * lab;
    return mat3x3f(
        4.0767416621, -1.2684380046, -0.0041960863,
        -3.3077115913, 2.6097574011, -0.7034186147,
        0.2309699292, -0.3413193965, 1.7076147010,
    ) * (l * l * l);
}

fn mix_oklab(a: vec3f, b: vec3f, t: f32) -> vec3f {
    return from_oklab(mix(to_oklab(a), to_oklab(b), t));
}

// Oklch: Oklab as lightness (0-1), chroma (0-0.4) and hue (radians).
fn to_oklch(c: vec3f) -> vec3f {
    let lab = to_oklab(c);
    let chroma = length(lab.yz);
    if (chroma < 0.001) { return vec3f(lab.x, 0.0, 0.0); } // a grey has no hue
    return vec3f(lab.x, chroma, atan2(lab.z, lab.y));
}

// What the screen can't show is cut off at 0.
fn from_oklch(lch: vec3f) -> vec3f {
    return max(from_oklab(vec3f(lch.x, lch.y * cos(lch.z), lch.y * sin(lch.z))), vec3f(0.0));
}

// Goes around the colour wheel, the short way: the colours between stay vivid, where `mix_oklab` goes
// through grey.
fn mix_oklch(a: vec3f, b: vec3f, t: f32) -> vec3f {
    return mix_around(a, b, t, false);
}

// The long way: a rainbow, through all the hues that `mix_oklch` skips.
fn mix_oklch_long(a: vec3f, b: vec3f, t: f32) -> vec3f {
    return mix_around(a, b, t, true);
}

fn mix_around(a: vec3f, b: vec3f, t: f32, long: bool) -> vec3f {
    let p = to_oklch(a);
    let q = to_oklch(b);
    let circle = 6.28318530718;
    var turn = q.z - p.z;
    turn -= circle * round(turn / circle);
    if (long) { turn += select(circle, -circle, turn > 0.0); }
    if (p.y == 0.0 || q.y == 0.0) { turn = 0.0; } // a grey takes the hue of the other
    let hue = select(p.z, q.z, p.y == 0.0) + turn * t;
    return from_oklch(vec3f(mix(p.xy, q.xy, t), hue));
}

// A colour by its numbers: good for picking hues by angle.
fn oklch(l: f32, c: f32, h: f32) -> vec3f {
    return from_oklch(vec3f(l, c, h));
}

// Filmic tone mapping (ACES fit, Narkowicz) for HDR light: bright values roll off.
fn tonemap(x: vec3f) -> vec3f {
    return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), vec3f(0.0), vec3f(1.0));
}

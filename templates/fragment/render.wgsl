// Rings of 2D noise that drift around the loop and lean away from the pointer.
use frame;
use fullscreen;
use math;
use noise;
use colour;

@fragment
fn fs(@builtin(position) position: vec4f) -> @location(0) vec4f {
    let p = centred(position.xy);
    let pixel = 2.0 / min(frame.size.x, frame.size.y);

    // Going round a circle in the noise's domain makes the loop seamless.
    let a = loop_angle();
    let drift = 0.6 * vec2f(cos(a), sin(a)) + 13.0 * f32(frame.seed % 1000u);
    var q = p;
    if (has_pointer()) {
        let away = p - pointer();
        q += 0.15 * away / (0.05 + dot(away, away));
    }
    let field = length(q) * 6.0 + 2.5 * fbm2(1.5 * q + drift, 4);

    // Bands along the field, drawn as anti-aliased lines.
    let band = fract(field) - 0.5;
    let width = fwidth(field);
    let line = stroke(band, 0.12, width);

    let background = hex(0x101418u);
    let ink = oklch(0.8, 0.12, 0.6 * field + a);
    return vec4f(mix(background, ink, line), 1.0);
}

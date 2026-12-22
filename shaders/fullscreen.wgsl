// One triangle that covers the whole target: `pass.draw(0..3, 0..1)`.
// The fragment shader gets `@builtin(position)` in pixels, from the top left.

@vertex
fn vs(@builtin(vertex_index) vertex: u32) -> @builtin(position) vec4f {
    let uv = vec2f(f32((vertex << 1u) & 2u), f32(vertex & 2u));
    return vec4f(2.0 * uv - 1.0, 0.0, 1.0);
}

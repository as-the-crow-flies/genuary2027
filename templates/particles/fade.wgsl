// Darken what is there a little every frame: trails.
use fullscreen;

const FADE: f32 = 0.06; // per frame: higher is shorter trails

@fragment
fn fs() -> @location(0) vec4f {
    return vec4f(0.0, 0.0, 0.0, FADE);
}

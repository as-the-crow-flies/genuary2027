# genuary 2027

One signed distance field a day for [Genuary](https://genuary.art), each in one shader. Rust +
wgpu: natively for developing and recording, and on the web, phones included, for the link in
the post.

## A day

```bash
./new.sh 7 "The prompt"     # days/07.wgsl, from the template days/00.wgsl
cargo run -r -- 7           # shaders reload when you save them
cargo run -r -- 7 --record  # out/07.mp4 for Instagram, and web/posters/07.jpg
git push                    # live at https://<you>.github.io/genuary2027/07/
```

`./new.sh 8 "The prompt" 7` starts from day 7 instead. A day defines what
[`shaders/render.wgsl`](shaders/render.wgsl) asks for:

```wgsl
// 07 · The prompt
use render;

const LOOP: f32 = 8.0;   // seconds
const FOG: f32 = 0.05;   // light scattered per unit of distance
const LIGHTS: u32 = 1u;

struct SceneState { clicks: u32 } // what to remember: see below

fn update_scene(state: SceneState, frame: Frame, pointed: Surface) -> SceneState {
    return state;
}

fn camera(state: SceneState, frame: Frame) -> Camera {
    return Camera(vec3f(0.0, 1.5, 6.0), vec3f(0.0, 0.7, 0.0), 2.0);
}

fn sun(state: SceneState, frame: Frame) -> Sun { // black: none
    return Sun(vec3f(-0.7, 0.6, 0.5), vec3f(1.0, 0.8, 0.6), 0.05);
}

fn sky(ray: vec3f, state: SceneState, frame: Frame) -> vec3f {
    return vec3f(0.03, 0.04, 0.08);
}

fn scene(p: vec3f, state: SceneState, frame: Frame) -> Surface {
    let floor = mat_surface(p.y, vec3f(0.4), 0.5, 0.0); // distance, colour, roughness, metal
    let up = vec3f(0.0, 0.9 + 0.2 * sin(turn(frame.time)), 0.0); // `turn` goes round once in a LOOP
    let gold = mat_surface(sdf_sphere(p - up, 0.7), vec3f(1.0, 0.7, 0.3), 0.2, 1.0);
    return op_union(floor, gold);
}

fn lights(p: vec3f, i: u32, state: SceneState, frame: Frame) -> Light { // any shape: distance, size, colour
    return Light(sdf_torus(p - vec3f(0.0, 2.5, 0.0), 0.8, 0.03), 0.15, 20.0 * vec3f(1.0, 0.3, 0.2));
}

fn paint(s: Surface, state: SceneState, frame: Frame) -> vec3f {
    return natural(s);
}
```

What a function works with is in its arguments: what it is about first, then the day's `state`, and `frame`: the
time, the pointer and so on, in [`shaders/frame.wgsl`](shaders/frame.wgsl).

## Shapes

[`shaders/sdf.wgsl`](shaders/sdf.wgsl) has all of
[Inigo Quilez's primitives](https://iquilezles.org/articles/distfunctions/), from `sdf_sphere` to
`sdf_death_star`, and what you can do to one: `op_round`, `op_onion`, `op_extrusion`, `op_revolution`,
`op_elongate`, `op_symmetry`, `op_repetition`, `op_limited_repetition`, `op_twist`, `op_bend`. Two
surfaces combine with:

| | |
|---|---|
| `op_union(a, b)`, `op_smooth_union(a, b, k)` | Both; smooth melts their materials too |
| `op_subtraction(a, d)`, `op_smooth_subtraction(a, d, k)` | a, without the shape at distance d |
| `op_intersection(a, d)`, `op_smooth_intersection(a, d, k)` | a, only where that shape is too |
| `op_xor(a, b)` | Both, but not where they overlap |

`k` is as in his article; for `op_subtraction` he has the two the other way around. For plain
distances there are `min`, `max` and `smooth_min`.

## Remember

The scene and the sound each have a state. An update gets the old one and returns the next:

| State | Update | When | Goes to |
|---|---|---|---|
| `SceneState` | `update_scene` | before every picture | `camera`, `sun`, `sky`, `scene`, `lights`, `paint`, `update_sound` |
| `SoundState` | `update_sound` | before every sample | `sound` |

What is in them is up to the day, and they start as zeros.

```wgsl
struct SceneState { clicks: u32, red: u32 }

fn update_scene(state: SceneState, frame: Frame, pointed: Surface) -> SceneState {
    var next = state;
    if (frame.clicks != state.clicks) { // a click
        next.clicks = frame.clicks;
        if (pointed.id == 1.0) { next.red = 1u - state.red; } // on what has tag 1
    }
    return next;
}
```

`pointed` is the `Surface` under the pointer, with its `id`, `position` and `normal`: enough to change a thing or
to put one on it, as the template does. Use `frame.dt` to move things. In
`scene`, write out an array in the state (`state.balls[0]`, `[1]`, ...): a loop over it is slow there. `0` starts again, and so does saving a shader.

## Paint

How the picture looks in the end is up to the day. `paint` turns the surface at a pixel into its
colour:

```wgsl
// Toon: flat steps of light.
fn paint(s: Surface, state: SceneState, frame: Frame) -> vec3f {
    return tonemap(fogged(s.colour * bands(s.light, 4.0) + s.gloss, s));
}
```

- It gets the `Surface` that `scene` returned, with what the renderer found out: `pixel`,
  `position`, `normal`, `light`, `shadow`, `gloss`, `fog` and more. `Surface` in
  `shaders/render.wgsl` lists them. `distance` is now from the camera.
- What it draws gets anti-aliased.
- **`tag(surface, 1.0)`** in `scene` gives a thing an `id`, to paint it by. The rest is 0, the
  lights and the sky are -1.
- **`pixel`** is of a 1080 wide picture, also when the live one is smaller.
- **Glass** has its own normal, distance and id; what is behind it is in `gloss`.

`shaders/paint.wgsl` has `natural`, `fogged`, `bands` and `halftone`.

## Sound

`use sound;` and say where the speakers are at time `t`:

```wgsl
struct SoundState { clicks: u32, age: u32 } // what to remember

fn update_sound(state: SoundState, scene: SceneState, frame: Frame, picture: texture_2d<f32>) -> SoundState {
    var next = state;
    next.age++; // in samples
    if (frame.clicks != state.clicks) { // a click
        next.clicks = frame.clicks;
        next.age = 0u;
    }
    return next;
}

fn sound(t: f32, state: SoundState) -> vec2f { // left and right, -1 to 1
    let age = f32(state.age) / RATE;
    let hum = 0.1 * sine(110.0 * t);
    let beep = 0.3 * sine(440.0 * age) * exp(-5.0 * age);
    return vec2f(hum + beep); // sounds at once: add them
}
```

- `t` goes from 0 to `LOOP`, and then from 0 again. It runs on the GPU and reloads when you save.
- Anything can drive it: the time, the `scene`, the pointer, or the last `picture`, with
  `colour_at(picture, frame.pointer)`. The template plucks a string where you click.
- `update_sound` runs for every sample, so a filter can be kept in the state too.
- Natively it plays at once. On the web it is off until you press the icon: browsers want that.
- A click is heard after about 80 ms (`AHEAD` in `src/app.rs`), and what the speaker adds:
  bluetooth is often 200 ms. The picture waits for the sound, so they stay together.

## Light

Light is in closed form: no noise.

- **Materials.** Diffuse under a GGX gloss, by `roughness` and `metal`. `emission` makes a
  surface look bright, but it lights nothing.
- **Translucent** things (`mat_translucent`: wax, skin, leaves) let light through. A broad cone from
  the surface towards each light, and one straight back for the sky, adds up how much material
  is in the way; Kubelka and Munk's equations for a scattering layer turn that into light. A
  white sheet of thickness `depth` lets half through.
- **Glass** (`mat_glass`) refracts, reflects inside, and colours light by the distance it goes. To
  put something inside, cut room for it with `op_subtraction`.
- **Anti-aliasing.** One ray per pixel, then 4 more in a fixed pattern where a pixel differs from
  its neighbours, whatever the edge is: an outline, a pattern, a shadow, something behind glass.
  So a day with fine detail everywhere is slower. Live and in recordings alike.
- **Lights** are any shape: `lights(p, i, ...)` gives light 0, 1, ... up to `LIGHTS`, or none if that is
  0. `colour` is how bright it looks. It lights things as a ball of radius `size` would, from its
  nearest point. A shape with arms, like a star, can leave a faint line where the nearest arm changes.
- **Shadows** are soft, for the sun and every light, by its size
  ([Inigo Quilez](https://iquilezles.org/articles/rmshadows/)). Each costs a march per pixel:
  the number of lights is what makes a day slow.
- **Fog** is the same everywhere. Far things fade into `sky`, and lights glow in it.

What it leaves out: surfaces reflect the sky, the sun and the lights, not each other; glass
casts a tinted shadow with a dark rim, but no caustics; a light's glow has no shadows. Only a ball
lights exactly as it should; for other shapes `size` is up to you. Translucent balls
are within about 0.06 (of 1) of a random walk of light, thin sheets within about 0.15.

| Key | What it does |
|-----|--------------|
| Space | Pause; `.` steps one frame |
| `0` | Start again |
| `M` | Sound on or off |
| `N` | New seed (shown in the title; on the web it goes in the address, `?seed=`) |
| `S` | Save a PNG of the artboard at full size in `out/` (native) |
| `O` | Dim what Instagram's 3:4 profile grid crops away |
| Mouse, finger | `frame.pointer`, `frame.down` while pressed, and `frame.clicks` |

`--record [seconds]` records one loop (`const LOOP`) at exactly 60 fps, without a
window, as H.264 (with AAC sound) for Instagram. `--blur 8` adds up 8 sub-frames per frame across a 180° shutter: motion blur.
`--seed N` picks the variant. Needs `ffmpeg` (`brew install ffmpeg`).

## Web

```bash
./web/build.sh && python3 -m http.server 8123 -d dist
```

`/` is the gallery (newest first, with the posters), `/07/` is day 7: the picture on a white
page, and beside it (below it on a phone) its title, a home icon to the gallery, `<` and `>` to the days
before and after, and an icon for the sound. Pushing to `main`
deploys to GitHub Pages (Settings → Pages → Source: GitHub Actions). WebGPU runs in Chrome,
Edge, Safari on macOS and iOS 26+, and Chrome on Android 12+; elsewhere the page shows the
poster. The wasm is about 180 KB gzipped.

## How it works

- **The artboard.** A day draws into a fixed 1080 × 1080 `rgba16float` texture in linear
  colour, which is shown with white around it, or turned into 8-bit sRGB with a dither (no
  banding after Instagram's compression) for stills and video. So the desktop, the phone and
  the video show the same picture.
- **Speed.** Live, the artboard is at most as large as the screen shows it, and it shrinks until
  the device makes 60 fps (`Pace` in `src/clock.rs`), so phones keep up. Stills and video are
  always 1080 × 1080. What costs time is shadows: a march per light per pixel. Fewer lights,
  and a `scene` with fewer shapes, are what makes a day fast.
- **Time.** Live, `frame.time` moves on by the real time between display refreshes, at any
  refresh rate. A recording steps exactly 1/60 s per frame.
- **Portable.** The device asks for WebGPU's default limits, natively too: what runs on
  the Mac runs on a phone.
- **Shaders.** `use name;` inlines `name.wgsl`, from next to the file or from `shaders/`.
  `cargo build` validates every shader with naga and points errors at the original file and
  line, and embeds them for the web. Natively they're read from disk and reload on save; a
  broken edit logs its error and the last good one runs on.

## Layout

| Path | What it is |
|------|------------|
| `days/` | The days; `00.wgsl` is the template |
| `shaders/render.wgsl` | March, materials, glass, lights, shadows, fog |
| `shaders/paint.wgsl` | For `paint`: natural, toon, halftone |
| `shaders/sound.wgsl` | Runs a day's `update_sound` and `sound` |
| `shaders/sdf.wgsl` | Shapes, and operations on them |
| `shaders/` | Also `frame`, `colour`, and `hash` and `noise` to `use` when needed |
| `src/scene.rs` | A day's pipeline, `Frame`, loading shaders |
| `src/app.rs`, `src/clock.rs` | Window, input, the frame loop, hot reload, live resolution |
| `src/finish.rs`, `shaders/finish.wgsl` | Artboard → screen, PNG, video, motion blur |
| `src/gpu.rs`, `src/record.rs` | wgpu helpers; recording without a window, `ffmpeg` |
| `src/sound.rs` | Makes the samples on the GPU |
| `src/speaker.rs`, `src/web/speaker.js` | Play them: with `cpal`, or an audio worklet |
| `src/web/`, `web/` | The web entry point, the page, the gallery, `build.sh` |

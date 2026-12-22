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

const LOOP: f32 = 8.0;   // seconds; `turn()` goes round once
const FOG: f32 = 0.05;   // light scattered per unit of distance
const LIGHTS: u32 = 1u;

fn camera() -> Camera { return Camera(vec3f(0.0, 1.5, 6.0), vec3f(0.0, 0.7, 0.0), 2.0); }
fn sun() -> Sun { return Sun(vec3f(-0.7, 0.6, 0.5), vec3f(1.0, 0.8, 0.6), 0.05); } // black: none
fn sky(ray: vec3f) -> vec3f { return vec3f(0.03, 0.04, 0.08); }

// A glowing tube from a to b; a = b is a ball.
fn light(i: u32) -> Light {
    return Light(vec3f(-1.0, 2.0, 0.0), vec3f(1.0, 2.0, 0.0), 0.04, 20.0 * vec3f(1.0, 0.3, 0.2));
}

fn scene(p: vec3f) -> Surface { // distance, colour, roughness, metal
    let floor = surface(p.y, vec3f(0.4), 0.5, 0.0);
    return join(floor, surface(sphere(p - vec3f(0.0, 0.7, 0.0), 0.7), vec3f(1.0, 0.7, 0.3), 0.2, 1.0));
}

fn paint(g: Layers, p: vec2f) -> vec3f { return natural(g); }
fn ink(colour: vec3f, p: vec2f) -> vec3f { return colour; }
```

## Paint and ink

How the picture looks in the end is up to the day, in two steps:

```wgsl
// Toon: flat steps of light.
fn paint(g: Layers, p: vec2f) -> vec3f {
    return tonemap(fogged(g.albedo * bands(g.light, 4.0) + g.gloss, g));
}

// Lines around things.
fn ink(colour: vec3f, p: vec2f) -> vec3f {
    return mix(colour, vec3f(0.01), outline(p, 4.0));
}
```

- **`paint`** turns the layers of one pixel into its colour. `Layers` in `shaders/render.wgsl`
  lists them: position, normal, depth, id, albedo, light, shadow, gloss, fog and more. They aren't
  stored, so there can be as many as you like. What it draws gets anti-aliased.
- **`ink`** gets the anti-aliased colour, and can look around: `colour_at(p)` for the colour of
  any pixel (not anti-aliased yet), `pixel_at(p)` for its normal, depth and id. Only these are stored. What it draws
  isn't anti-aliased, so give it soft edges, as `outline` and `halftone` have.
- **`tag(surface, 1.0)`** in `scene` gives a thing an id, to paint or outline it by. The rest is
  0, the lights and the sky are -1.
- **`p`** is in pixels of a 1080 wide picture, also when the live one is smaller.
- **Glass** has its own normal, depth and id; what is behind it is in `gloss`.

`shaders/paint.wgsl` has `natural`, `fogged`, `bands`, `halftone` and `outline`.

## Sound

`use sound;` and say what the next sample is, 48,000 times a second:

```wgsl
struct Memory { phase: f32, low: f32 } // whatever you need to remember, in `memory`

fn sound() -> vec2f { // left and right, -1 to 1
    if (every(0.5)) { pluck(scale(u32(2.0 * now()) % 8u), 0.3); }
    if (clicked()) { pluck(880.0, 1.0); }
    memory.phase = cycle(memory.phase, 110.0);
    memory.low = lowpass(memory.low, saw(memory.phase), 400.0);
    let x = 0.8 * plucked() + 0.1 * memory.low; // sounds at once: add them
    return vec2f(echo(0u, x, 0.375, 0.3), echo(1u, x, 0.5, 0.3));
}
```

- It runs on the GPU, in the day's shader, and reloads when you save. `frame.pointer`,
  `colour_at` and `pixel_at` work here too, so the picture can make sound.
- [`shaders/sound.wgsl`](shaders/sound.wgsl) has `now`, `every`, `clicked`; `cycle`, `sine`, `saw`,
  `hiss`, `scale`; `lowpass`, `echo` (4 lines); `pluck` and `plucked` (8 strings at once).
- For a video that loops, repeat after `LOOP`: a tune of 8 seconds, a hum of a whole number of
  waves. What still rings at the end is there at the start.
- Natively it plays at once. On the web it is off until you press the icon: browsers want that.
- A click is heard after about 80 ms (`AHEAD` in `src/app.rs`), and what the speaker adds:
  bluetooth is often 200 ms. The picture waits for the sound, so they stay together.
- The template's sound takes 3 to 4% of the GPU of an M3 Pro. `cargo test -r -- --ignored
  --nocapture cost` measures it.

## Light

Light is in closed form: no noise.

- **Materials.** Diffuse under a GGX gloss, by `roughness` and `metal`. `emission` makes a
  surface look bright, but it lights nothing.
- **Translucent** things (`translucent`: wax, skin, leaves) let light through. A broad cone from
  the surface towards each light, and one straight back for the sky, adds up how much material
  is in the way; Kubelka and Munk's equations for a scattering layer turn that into light. A
  white sheet of thickness `depth` lets half through.
- **Glass** (`glass`) refracts, reflects inside, and colours light by the distance it goes. To
  put something inside, `carve` room for it.
- **Anti-aliasing.** One ray per pixel, then 4 more in a fixed pattern where a pixel differs from
  its neighbours, whatever the edge is: an outline, a pattern, a shadow, something behind glass.
  So a day with fine detail everywhere is slower. Live and in recordings alike.
- **Lights** are spheres and tubes. One radiance says how bright a light looks, how much it
  lights surfaces, how it shows in glossy ones and how much it glows in the fog.
- **Shadows** are soft, for the sun and every light, by its size
  ([Inigo Quilez](https://iquilezles.org/articles/rmshadows/)). Each costs a march per pixel:
  the number of lights is what makes a day slow.
- **Fog** is the same everywhere. Far things fade into `sky`, and lights glow in it.

What it leaves out: surfaces reflect the sky, the sun and the lights, not each other; glass
casts a tinted shadow with a dark rim, but no caustics; a light's glow has no shadows. Tubes are up to about a third
too bright close by, their glow is within about 25% of the real thing, and translucent balls
are within about 0.06 (of 1) of a random walk of light, thin sheets within about 0.15.

| Key | What it does |
|-----|--------------|
| Space | Pause; `.` steps one frame |
| `0` | Start again |
| `M` | Sound on or off |
| `N` | New seed (shown in the title; on the web it goes in the address, `?seed=`) |
| `S` | Save a PNG of the artboard at full size in `out/` (native) |
| `O` | Dim what Instagram's 3:4 profile grid crops away |
| Mouse, finger | `frame.pointer`, and `frame.down` while pressed |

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
| `shaders/paint.wgsl` | For `paint` and `ink`: natural, toon, halftone, outlines |
| `shaders/sound.wgsl` | Sound: tones, strings, filters, echo |
| `shaders/sdf.wgsl` | Shapes, `rotate`, `repeat` |
| `shaders/` | Also `frame`, `colour`, and `hash` and `noise` to `use` when needed |
| `src/scene.rs` | A day's pipeline, `Frame`, loading shaders |
| `src/app.rs`, `src/clock.rs` | Window, input, the frame loop, hot reload, live resolution |
| `src/finish.rs`, `shaders/finish.wgsl` | Artboard → screen, PNG, video, motion blur |
| `src/gpu.rs`, `src/record.rs` | wgpu helpers; recording without a window, `ffmpeg` |
| `src/sound.rs` | Makes the samples on the GPU |
| `src/speaker.rs`, `src/web/speaker.js` | Play them: with `cpal`, or an audio worklet |
| `src/web/`, `web/` | The web entry point, the page, the gallery, `build.sh` |

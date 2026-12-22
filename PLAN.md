# genuary2027: plan

A small Rust + wgpu kit for 31 daily sketches. One sketch a day, written in plain `wgpu` and WGSL,
running natively (develop, record), on the web (share), and on phones (the link in the post).

## Principles

- **Tiny, elegant, simple** (from grain). Plain `wgpu`, few files, no ECS, no scene graph,
  no render graph. A helper goes into the kit only once two days needed it.
- **One artboard, everywhere.** Every sketch draws into a fixed-size canvas (default 1080×1920,
  9:16 for Reels; a day may pick another size), letterboxed into the window. Desktop, phone and the video show the same picture.
- **Time is a frame number, not a wall clock.** A sketch sees `frame`, `time = frame / fps` and,
  for loops, `phase = time / duration` in [0, 1). Live, grain's `Shutter` paces frames on a fixed
  grid at any refresh rate; recording steps one frame at a time. So the video is exactly what you
  saw, and simulations are deterministic (fixed `dt`, seed per day).
- **Portable by default.** Request WebGPU's *default* limits and no optional features, natively
  too, so what works on the Mac also works on an iPhone. (The workshop asks for `adapter.limits()`,
  which hides that.) A sketch that needs more must ask for it and say so.
- **Web is first-class, phones included.** Mobile web is the "mobile" target: the link goes to a
  page that runs on iOS Safari and Android Chrome. Where there is no WebGPU, the page plays the
  recorded video instead.

## What comes from where

| From grain                                                       | From webgpu-workshop                                   |
|------------------------------------------------------------------|--------------------------------------------------------|
| `build.rs` + `build/shader.rs`: `use name;` imports, naga validation with errors at the original file and line, shaders embedded for the web | The `App` trait (`new`, `update`, `render`, `reloaded`) as `Sketch` |
| `Shutter`: fixed-grid pacing, and sub-frame time for motion blur | `Context` shared with the sketch (device, queue, globals) |
| The `bind(device, layout, &[(binding, buffer)])` helper and auto layouts (`layout: None`) | Hot reload by calling `Sketch::new` again; `reloaded(old)` keeps sliders |
| Letterboxing (`window_to_image`), present pass, sRGB in the shader | One wasm with a URL router (`web.rs`), errors shown on the page |
| Blue noise, `hash.wgsl`, `film.wgsl` / grain as an optional look | WGSL lib: `sdf2d`, `sdf3d`, `colormap`, `camera`, `intersect`, `aa`, `math`, `random` |
| GitHub Pages workflow, `index.html` WebGPU check, Zed tasks, `launch.json` | |

## Layout

```
genuary2027/
  Cargo.toml  build.rs  build/shader.rs
  src/
    lib.rs        Sketch trait, Context, Globals, the `days!` registry
    app.rs        window, frame loop, input (mouse + touch as one pointer)
    clock.rs      Shutter: fixed fps grid, pause, step, loop phase
    canvas.rs     the artboard: an offscreen texture, letterboxed present, resize-safe
    kit.rs        helpers: bind(), fullscreen(), compute(), PingPong<T>, Accumulator
    record.rs     native only: frames -> ffmpeg -> mp4 + poster.jpg
    web.rs        router (?day=7 and /07/), canvas, DPR cap, fallback
  shaders/        shared WGSL: hash, noise (value, simplex, fbm, curl), sdf2d, sdf3d,
                  colour (oklab, cosine palettes), camera, film (grain), dither
  days/
    01/  main.rs  *.wgsl  README.md (prompt, notes, what I learned)
    02/  ...
  templates/      fragment/  raymarch/  particles/  pingpong/
  web/index.html  gallery: one poster per day, links to /07/
  .github/workflows/pages.yml
```

One crate, one binary, one wasm. Days are modules listed once in `days![d01, d02, ...]`; the same
list routes natively (`cargo run -r -- 7`) and on the web (`/07/`). Building everything every time
means a change to the kit that breaks an old day fails the build, not the live link.

## The `Sketch` trait

```rust
pub trait Sketch: Sized + 'static {
    /// Size, fps, loop length. Defaults: 1080×1920, 30 fps, no loop.
    fn config() -> Config { Config::default() }
    async fn new(ctx: &mut Context) -> Self;
    fn reloaded(&mut self, _old: &Self) {}
    /// Compute passes: once per frame, never while paused. `ctx.dt` is fixed.
    fn update(&mut self, _ctx: &Context, _encoder: &mut wgpu::CommandEncoder) {}
    /// Draw into the artboard (`target`, `ctx.format`). The kit presents it.
    fn render(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder, target: &wgpu::TextureView);
}
```

The `Globals` uniform (binding 0 by convention, as in the workshop): `resolution`, `time`, `dt`,
`frame`, `phase`, `seed`, `pointer` (artboard pixels, -1 when absent), `pointer_down`.
Kept small: a 3D camera is a kit helper a day opts into, not a global.

## Rendering techniques: primitives, not features

Build the primitives below once; each technique is then a template of 100–200 lines.

| Primitive (kit)                          | Gives                                                         |
|------------------------------------------|---------------------------------------------------------------|
| `fullscreen(module)` render pipeline     | Fragment-only (shadertoy style), SDF raymarching, post passes |
| `compute(module, entry)` + `bind`        | Particles, cellular automata, any simulation                  |
| `PingPong<Buffer \| Texture>`            | Reaction-diffusion, fluids, feedback trails, Game of Life     |
| `Accumulator` (sum N sub-frames)         | Path tracing, motion blur in recordings, long exposures       |
| Instanced quads / lines from a buffer    | Particles, flow fields drawn as strokes, plotter-like lines   |
| Optional depth texture                   | Real 3D geometry, when a day needs meshes                     |
| `film` pass (from grain), blue-noise dither | A shared look, and no banding after Instagram's compression |

## Recording for Instagram

```bash
cargo run -r -- 7 --record            # the loop, or 10 s
cargo run -r -- 7 --record 15s --blur 8
```

- Renders the artboard offscreen at full size, independent of the window, one frame per step.
- `copy_texture_to_buffer` -> map -> raw RGBA into `ffmpeg` (a subprocess, not a crate):
  H.264, `yuv420p`, CRF 16–18, 30 fps, `+faststart`. Writes `out/07.mp4` and `out/07.jpg` (poster).
- `--blur N` accumulates N sub-frames across the shutter (grain's model): smooth motion that
  compresses better.
- Loops: when `Config::duration` is set, `phase` wraps exactly, so the reel loops seamlessly.
- Dither (blue noise) before 8-bit output: Instagram's encoder turns smooth gradients into bands.
- Upload rows in the readback must be padded to 256 bytes; 1080 × 4 = 4320 isn't, so pad and strip.

## Web and phones

- `wasm-pack build --target web`, as in both projects; GitHub Pages via the same workflow.
- Clean links for the bio and posts: `<you>.github.io/genuary2027/07/`. The workflow writes a
  small `07/index.html` for every day (same wasm, day baked in), plus the gallery.
- Touch: winit's `Touch` events and the mouse fold into one `pointer`. `touch-action: none`
  on the canvas so the page doesn't scroll or zoom.
- Performance: cap the device pixel ratio for the present pass; the artboard keeps its own size,
  and a sketch can lower it on phones with `ctx.quality`. Test on a real iPhone early (Safari
  Web Inspector over USB), as thermal throttling only shows after a minute.
- WebGPU is on by default in Safari on iOS 26+, and in Chrome on Android 12+ (Qualcomm/ARM GPUs;
  Samsung Xclipse still in progress). Not yet in Firefox on Android. Everywhere else, the page
  shows `07.mp4` and a note.
- Mobile limits to keep in mind: `rgba32float` isn't filterable, `rgba16float` is the safe
  storage/render format, fewer storage buffers per stage, 256 workgroup invocations.

## Keys

| Key | What it does |
|-----|--------------|
| Space | Pause; `.` steps one frame |
| `S` | Save a PNG of the artboard at full size (native) |
| `N` | New seed, shown in the title and in the URL (`?seed=`), so a variant can be shared |
| `0` | Back to the start of the loop |
| `O` | Overlay Instagram's safe area and the 3:4 grid crop |

## 9:16 and Instagram

- Reels' own UI covers the bottom ~20% (caption, buttons) and the top ~10%: keep the subject in the
  middle. The profile grid shows a centred 3:4 crop (1080×1440). `O` draws both.
- 1080×1920 at 30 fps; Reels allow up to 90 s, but 10–20 s loops are what people replay.
- On a desktop browser the 9:16 artboard is a tall strip with black sides; on a phone held upright
  it fills the screen. That suits a link opened from Instagram, which is on a phone.

## What other boilerplates do

Most Genuary repos are p5.js, a folder per day, plus a static gallery. The Rust ones use nannou
(now on Bevy) and few are deployed to the web. The tools worth borrowing from are canvas-sketch and its
successors (ssam, fragment), and shader tools like cuneus.

| Seen elsewhere | Take it? |
|----------------|----------|
| canvas-sketch's settings: `dimensions`, `fps`, `duration`, a 0–1 `playhead`, `totalFrames` | Yes: `Config` and `phase` are exactly this |
| canvas-sketch's `--stream`: frames straight into ffmpeg instead of a PNG sequence | Yes: `--record` |
| A key for a still at full size (canvas-sketch's Cmd+S, nannou's `capture_frame`) | Yes: `S` |
| A seed you can see and share (common in p5 / fxhash work) | Yes: `N` and `?seed=` |
| Folder per day, README with the prompt, gallery of thumbnails | Yes |
| Auto-generated sliders from parameters (fragment, cuneus, the workshop's egui) | No: shader constants + hot reload |
| In-browser recording (canvas-record, CCapture, MediaRecorder) | No: native ffmpeg is deterministic and full quality. Maybe later, to record a phone-only touch sketch |
| A big framework (nannou, Bevy) | No: its own update cycle, slow builds, a large wasm |

## Daily workflow

```bash
cargo run -r -- new 7 --from particles   # copies templates/particles to days/07, registers it
cargo run -r -- 7                         # develop, shaders hot reload
cargo run -r -- 7 --record                # out/07.mp4 + out/07.jpg
git push                                  # live at /07/
```

## Milestones (Dec 18 → Jan 1)

- **M0 skeleton**: window, `Sketch`, router, `Shutter` clock, artboard + letterbox, shader
  imports and hot reload, one fragment-only day. Native and web.
- **M1 recording**: offscreen render, readback, ffmpeg, poster, loops, `--blur`.
- **M2 deploy + phones**: Pages workflow with per-day pages, gallery, touch, fallback video.
  Test on an iPhone and an Android phone.
- **M3 kit + templates**: `PingPong`, `compute`, `Accumulator`, instanced quads, film pass;
  templates for fragment, raymarch, particles and ping-pong.
- **M4 dry run**: two or three practice days from last year's prompts, to find what's missing
  before Jan 1. Then freeze the kit, and only promote helpers when a second day needs them.

## Not now

Native iOS/Android apps (winit and wgpu support them, but packaging, signing and stores cost
days; the web link already runs on phones), audio, a render graph, Rust hot reload, WebGL fallback, a UI
(no egui: every knob is a constant in the shader, and hot reload makes that the slider).

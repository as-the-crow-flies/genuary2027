# genuary 2027

One SDF a day for Genuary, each in one shader, natively (develop, record for Instagram) and
on the web (the live link, which should run on phones). Rust + wgpu. See README.md.

## Principles

- **Tiny, elegant, simple** (from `~/Projects/grain` and `~/Projects/webgpu-workshop`).
  A day is WGSL only; the Rust side owns the window, time, the artboard and output. A helper
  goes into `shaders/` once a second day needs it.
- **Only SDFs, shaded in closed form.** Sun, sky, lights of any shape, uniform
  fog, glass, translucency (a cone and Kubelka-Munk). No sampling, no noise, no accumulation. The only
  compute shaders are the sound and the day's `update_scene`.
- **Lean dependencies, for the web.** wgpu 31 (WebGPU only on wasm: no wgpu-core, naga or
  WebGL there), winit 0.30, bytemuck, log, web-time, and the wasm glue; natively also cpal, for sound. No egui, no glam,
  no image crates: `ffmpeg` encodes. No new dependency without a clear need.
- **No UI** for the art (the web page has a title and links beside it). Every knob is a constant in a shader; hot reload is the slider.
- **One artboard.** 1080 × 1080 (`SIZE` in `src/gpu.rs`), `rgba16float`, linear colour.
  Screen, PNG and video are made from it by `shaders/finish.wgsl`.
- **Time is seconds, not frames.** Live: `frame.time` adds the real time between display
  refreshes (capped at 0.1 s). Recording: exactly 1/60 s per frame.
- **Speedy, for phones.** Live resolution follows the device (`Pace`), so never count on 1080
  pixels: use `centred` and `frame.size`. Time changes to `render.wgsl` before and after;
  `--record 0.1 --blur 64` minus `--blur 8` times the GPU, without a window.
- **Portable.** `Limits::default()` (WebGPU's), natively too.

## Conventions

- `shaders/render.wgsl` has the entry point and calls what a day defines: `LOOP`, `FOG`,
  `LIGHTS`, `SceneState`, `update_scene`, `camera`, `sun`, `sky`, `scene`, `lights`,
  `paint`. It is only validated through a day.
- `src/scene.rs` reads the line `const LOOP: f32 = 8.0;` as text, for the length of a recording.
- The first line of a day, `// 07 · Title`, is its title in the gallery.
- Anti-aliasing is in `second_pass` in `shaders/render.wgsl`: more rays where the first
  pass shows contrast. No jitter between frames (it shimmers) and no coverage from distances (it
  only knows outlines): both were tried.
- `paint` gets the `Surface` itself, and runs for every ray. Nothing but its colour is stored, as
  phones are short of memory bandwidth: no G-buffer, no look at neighbours (there was an `ink`, it went).
- Nothing hidden in a day: states, `frame`, `pointed` and `picture` are arguments. The bindings behind them
  (`frame_now`, `state_now`, `painted`) are for the kit only, through `scene_now`, `light_now` and `sky_now`.
- `update_pass` writes `state_next`, which is copied to `state_now`, as `pointed` is found with the old one.
  Every pass binds `state_now`, used or not (`_ = &state_now`).
- An array in the state: in `scene`, write out `state.balls[0]`, `[1]`, ... A loop over it copies the whole
  state at every step, and was 60% slower; written out it costs nothing. In an update a loop is fine.
  Collect distances (`min`), not `Surface`s, and skip what is empty.
- `union` is a reserved word in WGSL, so operations are `op_...`. Shapes are `sdf_...` and materials
  `mat_...`, so a day can call its own things `box` or `glass`. Arguments: what stays comes first.
- `scene` has no lights in it, so they cast no shadow; `seen` has both. A light is only its distance,
  size and colour: measuring its shape was exact for tubes, and far too much code.
- The gloss of a light goes by how far the mirrored ray misses it, not by the direction to it: that
  jumps in the middle of a ring.
- `lights` gives one light: an array of them all, at every step, is slower.
- `natural` must keep giving the physical picture: compare day 00 before and after.
- Dense patterns are slow: each dot is an edge that asks for more rays.
- `shaders/sound.wgsl` assumes nothing about what drives a sound: clicks, strings and scales are the
  day's own. `sound_pass` works on a copy of `kept`: changing storage sample by sample goes wrong on Metal.
- Only one picture is with the GPU at a time (`busy` in `src/app.rs`): sound waits behind them all.
  Test at 120 Hz: at 60 Hz it doesn't show.
- A day has sound when a line starts with `fn sound(` (`src/scene.rs`, `web/build.sh`).
- `src/speaker.rs` and `src/web/speaker.js` must do the same.
- `BROAD` and `LEAK` were fitted to a random walk in balls and sheets; don't tune them by eye.
- `Frame` in `src/scene.rs` and `shaders/frame.wgsl` must match.
- Pipelines use layouts from the shader (`layout: None`): a bind group lists exactly the
  bindings that the entry point uses, or wgpu panics.
- WGSL has many reserved words (`target` among them): build.rs reports them at the file and line.
- Comments say why, and what a value means. Keep them short.
- Test natively with `--record 0.1`: it is headless, so no window gets in the way (also writes the middle frame to `web/posters/`), and on
  the web with `./web/build.sh` and a browser with WebGPU.

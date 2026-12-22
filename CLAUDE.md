# genuary 2027

One SDF a day for Genuary, each in one shader, natively (develop, record for Instagram) and
on the web (the live link, which should run on phones). Rust + wgpu. See README.md.

## Principles

- **Tiny, elegant, simple** (from `~/Projects/grain` and `~/Projects/webgpu-workshop`).
  A day is WGSL only; the Rust side owns the window, time, the artboard and output. A helper
  goes into `shaders/` once a second day needs it.
- **Only SDFs, shaded in closed form.** Sun, sky, emissive spheres and tubes, uniform
  fog, glass, translucency (a cone and Kubelka-Munk). No sampling, no noise, no accumulation. The only
  compute shader is the sound.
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
  `LIGHTS`, `camera`, `sun`, `sky`, `light`, `scene`, `paint`, `ink`. It is only validated through a day.
- `src/scene.rs` reads the line `const LOOP: f32 = 8.0;` as text, for the length of a recording.
- The first line of a day, `// 07 · Title`, is its title in the gallery.
- Anti-aliasing is in `second_pass` in `shaders/render.wgsl`: more rays where the first
  pass shows contrast. No jitter between frames (it shimmers) and no coverage from distances (it
  only knows outlines): both were tried.
- `paint` sees all `Layers` of its own pixel, and runs for every ray; `ink` runs once per pixel
  and sees its neighbours' colour, normal, depth and id. Only those are stored (16 bytes per
  pixel), as phones are short of memory bandwidth: add to `Layers`, not to the textures.
- `natural` must keep giving the physical picture: compare day 00 before and after.
- Dense patterns go in `ink`: in `paint` each dot is an edge that asks for more rays.
- Sound: `sound_pass` makes samples one after the other, in one invocation. Keep its state in
  `var<private>` and copy it to `kept` once per block: changing storage sample by sample gave wrong
  results on Metal. Do things four at a time (`Strings`): loops over an array were 3 times slower.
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

# genuary 2027

A small Rust + wgpu kit for Genuary: one sketch a day, natively (develop, record for
Instagram) and on the web (the live link, which should run on phones). See README.md.

## Principles

- **Tiny, elegant, simple** (from `~/Projects/grain` and `~/Projects/webgpu-workshop`).
  Plain `wgpu` in the sketches; the kit only owns the window, time, the artboard and output.
  A helper goes into `src/kit.rs` or `shaders/` once a second day needs it.
- **Lean dependencies, for the web.** wgpu 31 (WebGPU only on wasm: no wgpu-core, naga or
  WebGL there), winit 0.30, bytemuck, log, web-time, and the wasm glue. No egui, no glam,
  no image crates: `ffmpeg` encodes. No new dependency without a clear need.
- **No UI.** Every knob is a constant in a shader; hot reload is the slider.
- **One artboard.** 1080 × 1080 by default (`Config::size`), `rgba16float`, linear colour.
  Screen, PNG and video are made from it by `shaders/finish.wgsl`.
- **Time is `dt`.** Live: real time between display refreshes (capped at 0.1 s). Recording:
  exactly `1 / Config::fps` (60) per frame. Sketches move by `frame.dt`; fixed-step
  simulations keep the time they owe (see `templates/pingpong`).
- **Portable.** `Limits::default()` (WebGPU's), natively too. Use `rgba16float` for textures
  that are sampled, stored and rendered to; `rgba32float` isn't filterable everywhere.

## Conventions

- A sketch is `pub struct Day` implementing `Sketch` in `days/NN/main.rs` (or
  `templates/<name>/main.rs`), with its shaders next to it, loaded with
  `ctx.shader(here!("x.wgsl"))`. `./new.sh N template` makes one and registers it in
  `src/sketches.rs`.
- Pipelines use layouts from the shader (`layout: None`): a bind group lists exactly the
  bindings that the entry point uses, or wgpu panics. A shader that uses none (e.g. a fade)
  gets no bind group.
- `use frame;` declares `frame` at `@group(0) @binding(0)`; bind `ctx.frame_buffer` there.
  `Frame` in `src/lib.rs` and `shaders/frame.wgsl` must match.
- WGSL has many reserved words (`target` among them): build.rs reports them at the file and line.
- Comments say why, and what a value means. Keep them short.
- Test natively with `--record 2` (headless enough, and gives frames to look at), and on
  the web with `./web/build.sh` and a browser with WebGPU.

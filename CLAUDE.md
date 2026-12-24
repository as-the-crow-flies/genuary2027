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
- **Time is seconds, not frames.** Live: `FRAME.time` adds the real time between display
  refreshes (capped at 0.1 s). Recording: exactly 1/60 s per frame.
- **Speedy, for phones.** Live resolution follows the device (`Pace`), so never count on 1080
  pixels: use `centred` and `FRAME.size`. Time changes to `render.wgsl` before and after;
  `--record 0.1 --blur 64` minus `--blur 8` times the GPU, without a window.
- **Portable.** `Limits::default()` (WebGPU's), natively too.

## Conventions

- `shaders/render.wgsl` has the entry point and calls what a day defines: `LOOP`, `FOG`,
  `LIGHTS`, `SHADOWS`, `SceneState`, `update_scene`, `camera`, `sun`, `sky`, `scene`, `lights`,
  `paint`. It is only validated through a day.
- `src/scene.rs` reads the line `const LOOP: f32 = 8.0;` as text, for the length of a recording.
- A recording runs from `LOOP` to twice that, after a loop of 16 x 16 pixels for the state. So for a loop, what
  a day adds to its state follows `phase`, and its random numbers from the time come from `time_seed`.
- The first line of a day, `// 07 · Title`, is its title in the gallery. The second, if that is a comment
  too, is the description beside the picture.
- One ray per pixel. Anti-aliasing is `smoothed` in `shaders/finish.wgsl`: a filter along the edges of the finished
  picture. More rays at edges were sharper, but made a striped day twice as slow. No jitter between frames (it
  shimmers) and no coverage from distances (it only knows outlines): both were tried.
- Three passes: `air_pass` finds, for tiles of 8 x 8 pixels, how far there is only air, also from there to the sun
  (`Air`: a shadow ray stops where nothing can be in its way, which halved their steps); `look_pass` starts there and stores what a pixel sees (`Visible`), `paint_pass` paints it.
  `paint` reads `SURFACE`, or any pixel with `surface_at`.
- Phones are short of memory bandwidth, so store little: three textures, 24 bytes per pixel. What follows from
  the pixel (`ray`, `position`) is worked out again. The distance is in two parts, as 16 bits are too coarse.
- `air_pass` trusts only half of a distance: `scene` often promises more air than there is, and then the tiles
  show. After a change, compare many frames, also with things that melt together.
- A hit is exact (`march` draws a line through the last two distances, `slope` does the last bit): a point just
  under the surface shades itself, and makes bands or dark patches.
- Loops in a day must end: natively wgpu's check on that is off (`src/gpu.rs`), as it took a sixth of the time.
- No `lto`: speed of building goes before the size of the .wasm.
- `Surface` is what `scene` returns, and is copied at every step: nothing for `paint` goes in there.
- What a day reads besides its arguments is global and in capitals, so it isn't taken for a local: `FRAME`,
  `SCENE_STATE`, `SURFACE`. `ahead` and the stored textures are for the kit only.
- The state is only changed by returning the next one. `update_pass` writes `state_next`, which is copied to
  `SCENE_STATE`. Every pass binds that, used or not (`_ = &SCENE_STATE`).
- Don't hand a state with an array to `scene` as an argument: it is copied at every step, and was 60% slower.
- A loop in `scene` runs at every step: collect distances (`min`), not `Surface`s, and skip what is empty. Keep
  a list with the newest first, and `break` at the first that is over: day 00 got twice as fast.
- `union` is a reserved word in WGSL, so operations are `op_...`. Shapes are `sdf_...` and materials
  `mat_...`, so a day can call its own things `box` or `glass`. Arguments: what stays comes first.
- `scene` has no lights in it, so they cast no shadow; `seen` has both. A light is only its distance,
  size and colour: measuring its shape was exact for tubes, and far too much code.
- The gloss of a light goes by how far the mirrored ray misses it, not by the direction to it: that
  jumps in the middle of a ring.
- `lights` gives one light: an array of them all, at every step, is slower.
- `natural` must keep giving the physical picture: compare day 00 before and after.
- `Pace` takes from the time between frames whether it is too slow, and from the GPU's own time how much: the first
  is a whole number of refreshes, so on its own it got phones stuck at 30 fps.
- `SHADOWS = false` skips the marches to the sun and lights, but not those of translucent things: they are the material.
- `random` in `scene` is rolled at every step: keep the number in the state.
- The filter can't repair a pattern finer than a pixel: `paint` has to fade that itself.
- `shaders/sound.wgsl` assumes nothing about what drives a sound: clicks, strings and scales are the
  day's own. It keeps nothing from sample to sample.
- One time for picture and sound: `Together` in `src/clock.rs` never makes sound beyond the next picture, or
  what that adds to the scene would miss its start. `since` adds small differences: in `f32`, seconds alone
  are too coarse for sound after a minute.
- Only one picture is with the GPU at a time (`busy` in `src/app.rs`): sound waits behind them all.
  Test at 120 Hz: at 60 Hz it doesn't show.
- A day has sound when a line starts with `fn sound(` (`src/scene.rs`, `web/build.sh`).
- `src/speaker.rs` and `src/web/speaker.js` must do the same.
- `BROAD` and `LEAK` were fitted to a random walk in balls and sheets; don't tune them by eye.
- `Frame` in `src/scene.rs` and `shaders/frame.wgsl` must match.
- Pipelines use layouts from the shader (`layout: None`): a bind group lists exactly the
  bindings that the entry point uses, or wgpu panics.
- Safari is stricter than Chrome: no `let sun = sun();` (the build checks it), and it ignores `<base>` for an `import`
  in a page. Chrome doesn't show either, so test the web in Safari too.
- WGSL has many reserved words (`target` among them): build.rs reports them at the file and line.
- Comments say why, and what a value means. Keep them short.
- Test natively with `--record 0.1`: it is headless, so no window gets in the way, and on
  the web with `./web/build.sh` and a browser with WebGPU.

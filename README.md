# genuary 2027

One sketch a day for [Genuary](https://genuary.art), in Rust + wgpu: natively for
developing and recording, and on the web, phones included, for the link in the post.

## A day

```bash
./new.sh 7 particles        # days/07 from templates/particles (fragment, raymarch, particles, pingpong)
cargo run -r -- 7           # shaders reload when you save them
cargo run -r -- 7 --record  # out/07.mp4 for Instagram, and web/posters/07.jpg
git push                    # live at https://<you>.github.io/genuary2027/07/
```

Every knob is a constant in a shader: edit, save, look.

| Key | What it does |
|-----|--------------|
| Space | Pause; `.` steps one frame |
| `0` | Start again |
| `N` | New seed (shown in the title; on the web it goes in the address, `?seed=`) |
| `S` | Save a PNG of the artboard at full size in `out/` (native) |
| `O` | Dim what Instagram's 3:4 profile grid crops away |
| Mouse, finger | `frame.pointer`, and `frame.down` while pressed |

`--record [seconds]` records one loop (or `Config::seconds`) at exactly 60 fps, as H.264
for Instagram. `--blur 8` adds up 8 sub-frames per frame across a 180° shutter: motion blur.
`--seed N` picks the variant. Needs `ffmpeg` (`brew install ffmpeg`).

## Web

```bash
./web/build.sh && python3 -m http.server 8123 -d dist
```

`/` is the gallery (newest first, with the posters), `/07/` is day 7. Pushing to `main`
deploys to GitHub Pages (Settings → Pages → Source: GitHub Actions). WebGPU runs in Chrome,
Edge, Safari on macOS and iOS 26+, and Chrome on Android 12+; elsewhere the page shows the
poster. The wasm is about 170 KB gzipped.

## How it works

- **The artboard.** A sketch draws into `ctx.artboard`, a fixed 1080 × 1080 `rgba16float`
  texture in linear colour. The kit letterboxes it onto the screen, or turns it into 8-bit
  sRGB with a dither (no banding after Instagram's compression) for stills and video. So
  the desktop, the phone and the video show the same picture.
- **Time.** Live, each display refresh is a frame and moves on by the real time since the
  last one: `frame.dt`, at any refresh rate. A recording steps exactly 1/60 s per frame.
  Move things by `frame.dt`; a simulation that wants fixed steps keeps the time it owes and
  runs whole steps (see `templates/pingpong`). With `Config::duration`, `frame.phase` goes
  0 → 1 over a seamless loop.
- **Portable.** The device asks for WebGPU's default limits, natively too: what runs on
  the Mac runs on a phone.
- **Shaders.** `use name;` inlines `name.wgsl`, from next to the file or from `shaders/`.
  `cargo build` validates every shader with naga and points errors at the original file and
  line, and embeds them for the web. Natively they're read from disk and reload on save; a
  broken edit logs its error and the sketch runs on.

## Layout

| Path | What it is |
|------|------------|
| `src/lib.rs` | `Sketch`, `Config`, `Context`, `Frame` |
| `src/kit.rs` | Helpers: `render_pipeline`, `compute_pipeline`, `bind`, `storage`, `texture`, `PingPong`, `pass`, `dispatch`, `here!` |
| `src/app.rs` | Window, input, the frame loop, hot reload, recording |
| `src/clock.rs` | `dt` for the live view |
| `src/finish.rs`, `shaders/finish.wgsl` | Artboard → screen, PNG, video, motion blur |
| `src/record.rs` | Reading frames back, `ffmpeg` |
| `src/sketches.rs` | Every sketch by name; `new.sh` adds days |
| `src/web.rs`, `web/` | The web entry point, the page, the gallery, `build.sh` |
| `shaders/` | Shared WGSL: `frame`, `fullscreen`, `math`, `hash`, `noise`, `colour`, `sdf2d`, `sdf3d` |
| `templates/` | Starting points, runnable as `cargo run -r -- particles` |
| `days/` | The days |

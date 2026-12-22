//! A small kit for Genuary: one sketch a day, in plain `wgpu` and WGSL.
//!
//! The kit owns the window, the clock, the artboard and the way out (screen, PNG, MP4).
//! A sketch owns everything on the GPU: see [`Sketch`] and `templates/`.

// Sketches are modules of this crate, but say `genuary::...` like any user of it.
extern crate self as genuary;

mod app;
mod clock;
mod finish;
mod kit;
mod sketches;
#[cfg(not(target_arch = "wasm32"))]
mod record;
#[cfg(not(target_arch = "wasm32"))]
#[allow(dead_code)] // `imports` is only used by build.rs
#[path = "../build/shader.rs"]
mod shader;
#[cfg(target_arch = "wasm32")]
mod web;

pub use app::{run, Options, Record};
#[doc(hidden)]
pub use kit::kit_here;
pub use kit::{dispatch, pass, PingPong, Resource, Texture};
pub use sketches::{start, SKETCHES};

// So sketches use exactly these versions.
pub use {bytemuck, wgpu};

/// What a sketch is: the kit calls these, the sketch fills them in with plain `wgpu`.
pub trait Sketch: Sized + 'static {
    /// The artboard, the video's frame rate and the loop.
    fn config() -> Config {
        Config::default()
    }

    /// Make buffers, pipelines and bind groups. Called again when a shader changes, and
    /// on restart (`0`, `N`).
    fn new(ctx: &Context) -> Self;

    /// Natively, after a shader changed: `self` is new, `old` is what ran before. Copy over
    /// what should survive, such as the state of a simulation.
    fn reloaded(&mut self, _ctx: &Context, _old: Self) {}

    /// Compute passes, once per frame (`ctx.frame.dt` later than the last); never while paused.
    fn update(&mut self, _ctx: &Context, _encoder: &mut wgpu::CommandEncoder) {}

    /// Draw into `ctx.artboard`. The kit shows it, or records it.
    fn render(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder);
}

#[derive(Clone, Copy, Debug)]
pub struct Config {
    /// The artboard, in pixels. It is the same on every screen and in the video.
    pub size: [u32; 2],
    /// Frames per second of a recording, which steps exactly `1 / fps` per frame. Live, every
    /// display refresh is a frame, with the real time since the last one as `dt`.
    pub fps: f32,
    /// Seconds of a seamless loop: `frame.phase` goes from 0 to 1 in that time, and a
    /// recording is exactly one loop. `None`: it runs on, and records `seconds`.
    pub duration: Option<f32>,
    /// How long a recording is when there is no loop.
    pub seconds: f32,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            size: [1080, 1080],
            fps: 60.0,
            duration: None,
            seconds: 10.0,
        }
    }
}

/// Everything the kit shares with a sketch.
pub struct Context {
    pub device: wgpu::Device,
    pub queue: wgpu::Queue,
    /// What the sketch draws into: `config().size`, in [`ARTBOARD_FORMAT`], linear colour.
    /// It can be a render target, a storage texture (`texture_storage_2d<rgba16float, write>`)
    /// or a copy destination.
    pub artboard: Texture,
    /// The `Frame` uniform. `use frame;` in a shader declares it at `@group(0) @binding(0)`.
    pub frame_buffer: wgpu::Buffer,
    /// What is in `frame_buffer` now.
    pub frame: Frame,
    pub config: Config,
    /// Natively: set when a shader failed to compile, so a reload is not used.
    #[cfg(not(target_arch = "wasm32"))]
    pub(crate) failed: std::cell::Cell<bool>,
}

/// Linear, filterable, blendable and writable from compute on every WebGPU device.
pub const ARTBOARD_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba16Float;

/// Must match `struct Frame` in `shaders/frame.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Frame {
    /// The artboard, in pixels.
    pub size: [f32; 2],
    /// The pointer (mouse or finger) in artboard pixels, from the top left; negative when
    /// there is none.
    pub pointer: [f32; 2],
    /// Seconds since the start (it stands still while paused).
    pub time: f32,
    /// Seconds since the last frame: live, the real time between display refreshes (at most
    /// 0.1); recording, exactly `1 / fps` (divided by the sub-frames with `--blur`).
    /// Move everything by it.
    pub dt: f32,
    /// 0 to 1 over the loop (`Config::duration`); 0 without one.
    pub phase: f32,
    /// Frames since the start.
    pub index: u32,
    pub seed: u32,
    /// 1 while the mouse button or a finger is down.
    pub down: u32,
    pub fps: f32,
    pub duration: f32,
}

impl Context {
    /// A shader, by its path from the crate root (use [`here!`] for one next to the sketch).
    /// It was checked by `cargo build`, with its `use` imports inlined.
    ///
    /// Natively it is read again from disk, so editing it reloads the sketch. If it doesn't
    /// compile, the error is logged and the sketch keeps running as it was.
    pub fn shader(&self, path: impl AsRef<str>) -> wgpu::ShaderModule {
        let path = path.as_ref();
        let source = self.shader_source(path);
        self.device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some(path),
            source: wgpu::ShaderSource::Wgsl(source.into()),
        })
    }

    #[cfg(target_arch = "wasm32")]
    fn shader_source(&self, path: &str) -> String {
        built_shader(path).to_string()
    }

    #[cfg(not(target_arch = "wasm32"))]
    fn shader_source(&self, path: &str) -> String {
        let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
        let result = shader::flatten(root, path).and_then(|flat| {
            flat.validate()?;
            Ok(flat.source)
        });
        match result {
            Ok(source) => source,
            Err(error) => {
                log::error!("{error}");
                self.failed.set(true);
                SHADERS
                    .iter()
                    .find(|(p, _)| *p == path)
                    .map_or_else(String::new, |(_, source)| source.to_string())
            }
        }
    }
}

#[cfg(target_arch = "wasm32")]
fn built_shader(path: &str) -> &'static str {
    SHADERS
        .iter()
        .find(|(p, _)| *p == path)
        .map(|(_, source)| *source)
        .unwrap_or_else(|| panic!("no shader {path:?}"))
}

// `SHADERS`: every root shader, with its imports inlined; written by build.rs.
include!(concat!(env!("OUT_DIR"), "/shaders.rs"));

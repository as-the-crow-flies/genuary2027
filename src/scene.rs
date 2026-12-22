//! A day: one shader, `days/07.wgsl`, that draws the artboard (with `shaders/render.wgsl`).

use crate::gpu::{draw, Gpu, FORMAT};

/// What changes every frame. Must match `Frame` in `shaders/frame.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Debug, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Frame {
    pub size: [f32; 2],
    /// In artboard pixels, from the top left; negative when there is none.
    pub pointer: [f32; 2],
    /// Seconds. Live it moves on by the real time between display refreshes.
    pub time: f32,
    pub seed: u32,
    pub down: u32,
    pub _pad: u32,
}

impl Frame {
    pub fn new(seed: u32, size: [u32; 2]) -> Self {
        Self {
            size: size.map(|side| side as f32),
            pointer: [-1.0; 2],
            time: 0.0,
            seed,
            down: 0,
            _pad: 0,
        }
    }
}

/// The names of all days, in order: the last is the newest.
pub fn days() -> impl Iterator<Item = &'static str> {
    SHADERS
        .iter()
        .filter_map(|(path, _)| path.strip_prefix("days/")?.strip_suffix(".wgsl"))
}

pub struct Scene {
    /// One ray per pixel, into `first`; then more at the edges it shows.
    passes: [(wgpu::RenderPipeline, wgpu::BindGroup); 2],
    first: wgpu::TextureView,
    frame: wgpu::Buffer,
    /// `const LOOP` in the shader: how long a recording is.
    #[cfg_attr(target_arch = "wasm32", allow(dead_code))]
    pub seconds: f32,
}

impl Scene {
    pub fn new(gpu: &Gpu, day: &str, size: [u32; 2]) -> Result<Self, String> {
        let source = shader(&format!("days/{day}.wgsl"))?;
        let seconds = source
            .lines()
            .find_map(|line| line.strip_prefix("const LOOP: f32 = ")?.split(';').next()?.parse().ok())
            .ok_or("a day needs a line like `const LOOP: f32 = 8.0;`")?;
        let module = gpu.module(source);
        let [once, edges] = ["fs", "edges"].map(|entry| gpu.pipeline(&module, entry, FORMAT, None));
        let first = gpu.artboard(size);
        let frame = gpu.uniform(size_of::<Frame>());
        let once_group = gpu.bind(&once, &[frame.as_entire_binding()]);
        let edges_group = gpu.bind(&edges, &[frame.as_entire_binding(), wgpu::BindingResource::TextureView(&first)]);
        Ok(Self {
            passes: [(once, once_group), (edges, edges_group)],
            first,
            frame,
            seconds,
        })
    }

    /// Draw at another size from now on.
    pub fn resize(&mut self, gpu: &Gpu, size: [u32; 2]) {
        self.first = gpu.artboard(size);
        let (edges, group) = &mut self.passes[1];
        *group = gpu.bind(edges, &[self.frame.as_entire_binding(), wgpu::BindingResource::TextureView(&self.first)]);
    }

    pub fn draw(&self, gpu: &Gpu, frame: &Frame, target: &wgpu::TextureView) {
        gpu.queue.write_buffer(&self.frame, 0, bytemuck::bytes_of(frame));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        for ((pipeline, group), target) in self.passes.iter().zip([&self.first, target]) {
            draw(&mut encoder, target, pipeline, group, false);
        }
        gpu.queue.submit([encoder.finish()]);
    }
}

/// A shader (path from the crate root) with its `use` imports inlined. Natively it is read
/// from disk, so it can be edited while running.
#[cfg(not(target_arch = "wasm32"))]
pub fn shader(path: &str) -> Result<String, String> {
    let flat = crate::shader::flatten(env!("CARGO_MANIFEST_DIR").as_ref(), path)?;
    flat.validate()?;
    Ok(flat.source)
}

/// On the web, the shaders build.rs checked and embedded.
#[cfg(target_arch = "wasm32")]
pub fn shader(path: &str) -> Result<String, String> {
    SHADERS
        .iter()
        .find(|(p, _)| *p == path)
        .map(|(_, source)| source.to_string())
        .ok_or_else(|| format!("no shader {path}"))
}

// `SHADERS`: every root shader, with its imports inlined; written by build.rs.
include!(concat!(env!("OUT_DIR"), "/shaders.rs"));

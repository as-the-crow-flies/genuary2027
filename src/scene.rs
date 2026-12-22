//! A day: one shader, `days/07.wgsl`, that draws the artboard (with `shaders/render.wgsl`).

use crate::gpu::{draw, Gpu, FORMAT};
use crate::sound::{Listen, Sound};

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
    first: wgpu::RenderPipeline,
    first_group: wgpu::BindGroup,
    second: wgpu::RenderPipeline,
    /// With `between`.
    second_group: wgpu::BindGroup,
    /// What the first pass leaves for the second: the painted colour, and the shape (normal,
    /// depth and id).
    between: [wgpu::TextureView; 2],
    frame: wgpu::Buffer,
    /// When the day has a `fn sound`.
    sound: Option<Sound>,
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
        let sounds = source.contains("\nfn sound(");
        let module = gpu.module(source);
        let first = gpu.pipeline(&module, "first_pass", &[FORMAT; 2], None);
        let second = gpu.pipeline(&module, "second_pass", &[FORMAT], None);
        let frame = gpu.uniform(size_of::<Frame>());
        let first_group = gpu.bind(&first.get_bind_group_layout(0), &[frame.as_entire_binding()]);
        let (between, second_group) = between(gpu, &second, &frame, size);
        let sound = sounds.then(|| Sound::new(gpu, &module, resources(&frame, &between)));
        Ok(Self {
            first,
            first_group,
            second,
            second_group,
            between,
            frame,
            sound,
            seconds,
        })
    }

    /// Draw at another size from now on.
    pub fn resize(&mut self, gpu: &Gpu, size: [u32; 2]) {
        (self.between, self.second_group) = between(gpu, &self.second, &self.frame, size);
        if let Some(sound) = &mut self.sound {
            sound.rebind(gpu, resources(&self.frame, &self.between));
        }
    }

    pub fn has_sound(&self) -> bool {
        self.sound.is_some()
    }

    /// Make the samples of `block`, and hand them to `then` when they are here. The day's sound can
    /// look at the last picture.
    pub fn listen(&self, gpu: &Gpu, frame: &Frame, block: Listen, then: impl FnOnce(&[f32]) + wgpu::WasmNotSend + 'static) {
        if let Some(sound) = &self.sound {
            gpu.queue.write_buffer(&self.frame, 0, bytemuck::bytes_of(frame));
            sound.make(gpu, block, then);
        }
    }

    pub fn draw(&self, gpu: &Gpu, frame: &Frame, target: &wgpu::TextureView) {
        gpu.queue.write_buffer(&self.frame, 0, bytemuck::bytes_of(frame));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        draw(&mut encoder, &self.between.each_ref(), &self.first, &self.first_group, false);
        draw(&mut encoder, &[target], &self.second, &self.second_group, false);
        gpu.queue.submit([encoder.finish()]);
    }
}

fn between(gpu: &Gpu, second: &wgpu::RenderPipeline, frame: &wgpu::Buffer, size: [u32; 2]) -> ([wgpu::TextureView; 2], wgpu::BindGroup) {
    let views = [gpu.artboard(size), gpu.artboard(size)];
    let group = gpu.bind(&second.get_bind_group_layout(0), &resources(frame, &views));
    (views, group)
}

/// Bindings 0, 1 and 2, of the second pass and of the sound.
fn resources<'a>(frame: &'a wgpu::Buffer, between: &'a [wgpu::TextureView; 2]) -> [wgpu::BindingResource<'a>; 3] {
    let [colour, shape] = between.each_ref().map(wgpu::BindingResource::TextureView);
    [frame.as_entire_binding(), colour, shape]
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

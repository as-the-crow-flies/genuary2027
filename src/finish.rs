//! The way out of the artboard (`shaders/finish.wgsl`): to the screen, letterboxed; to
//! 8 bits for stills and video; or added up, for motion blur.

use crate::gpu::{draw, Gpu, FORMAT, SIZE};

/// Must match `Params` in `shaders/finish.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Params {
    pub rect: [f32; 4],
    pub gain: f32,
    pub overlay: u32,
    pub noise: u32,
    pub _pad: u32,
}

impl Default for Params {
    /// One to one.
    fn default() -> Self {
        Self {
            rect: [0.0, 0.0, SIZE[0] as f32, SIZE[1] as f32],
            gain: 1.0,
            overlay: 0,
            noise: 0,
            _pad: 0,
        }
    }
}

/// Where the image goes.
#[derive(Clone, Copy)]
#[cfg_attr(target_arch = "wasm32", allow(dead_code))]
pub enum Out {
    /// The window: sRGB with dither, and the overlay.
    Screen,
    /// 8 bits, for a PNG or the video: sRGB with dither.
    Still,
    /// Linear colour, for motion blur: the first sub-frame, and the others added to it.
    Set,
    Add,
}

pub const STILL_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;

pub struct Finish {
    pipelines: [wgpu::RenderPipeline; 4],
    params: wgpu::Buffer,
    sampler: wgpu::Sampler,
}

impl Finish {
    pub fn new(gpu: &Gpu, screen: wgpu::TextureFormat) -> Self {
        let module = gpu.module(crate::scene::shader("shaders/finish.wgsl").unwrap());
        Self {
            pipelines: [
                gpu.pipeline(&module, "screen", &[screen], None),
                gpu.pipeline(&module, "still", &[STILL_FORMAT], None),
                gpu.pipeline(&module, "add", &[FORMAT], None),
                gpu.pipeline(&module, "add", &[FORMAT], Some(wgpu::BlendState::ADDITIVE)),
            ],
            params: gpu.uniform(size_of::<Params>()),
            sampler: gpu.device.create_sampler(&wgpu::SamplerDescriptor {
                mag_filter: wgpu::FilterMode::Linear,
                min_filter: wgpu::FilterMode::Linear,
                ..Default::default()
            }),
        }
    }

    pub fn draw(&self, gpu: &Gpu, out: Out, source: &wgpu::TextureView, target: &wgpu::TextureView, params: Params) {
        gpu.queue.write_buffer(&self.params, 0, bytemuck::bytes_of(&params));
        let pipeline = &self.pipelines[out as usize];
        let group = gpu.bind(
            &pipeline.get_bind_group_layout(0),
            &[
                wgpu::BindingResource::TextureView(source),
                wgpu::BindingResource::Sampler(&self.sampler),
                self.params.as_entire_binding(),
            ],
        );
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        draw(&mut encoder, &[target], pipeline, &group, matches!(out, Out::Add));
        gpu.queue.submit([encoder.finish()]);
    }
}

/// White around the artboard, of the window's shorter side. On the web the page leaves it, around
/// the canvas (web/index.html).
const MARGIN: f32 = if cfg!(target_arch = "wasm32") { 0.0 } else { 0.06 };

/// The artboard fit into `screen`, centred: x, y, width, height in pixels.
pub fn letterbox(screen: [u32; 2]) -> [f32; 4] {
    let [width, height] = SIZE.map(|side| side as f32);
    let [screen_width, screen_height] = screen.map(|side| side as f32);
    let scale = (screen_width / width).min(screen_height / height) * (1.0 - 2.0 * MARGIN);
    let (w, h) = (width * scale, height * scale);
    [0.5 * (screen_width - w), 0.5 * (screen_height - h), w, h]
}

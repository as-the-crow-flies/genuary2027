//! The way out of the artboard (`shaders/finish.wgsl`): to the screen, letterboxed; to
//! 8 bits for stills and video; or added up, for motion blur.

use crate::{Context, Resource, ARTBOARD_FORMAT};

/// Must match `Params` in `shaders/finish.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Default, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Params {
    pub rect: [f32; 4],
    pub gain: f32,
    pub overlay: u32,
    pub noise: u32,
    pub _pad: u32,
}

/// Where the image goes.
#[derive(Clone, Copy)]
#[cfg_attr(target_arch = "wasm32", allow(dead_code))]
pub enum Out {
    /// The window: sRGB with dither, and the overlay.
    Screen,
    /// 8 bits, for a PNG or the video: sRGB with dither.
    Still,
    /// Added up in linear colour, for motion blur.
    Add,
}

pub const STILL_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;

pub struct Finish {
    pipelines: [wgpu::RenderPipeline; 3],
    params: [wgpu::Buffer; 3],
    sampler: wgpu::Sampler,
}

impl Finish {
    pub fn new(ctx: &Context, screen: wgpu::TextureFormat) -> Self {
        let module = ctx.shader("shaders/finish.wgsl");
        let pipeline = |entry: &str, format: wgpu::TextureFormat, blend: Option<wgpu::BlendState>| {
            ctx.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(entry),
                layout: None,
                vertex: wgpu::VertexState {
                    module: &module,
                    entry_point: Some("vs"),
                    buffers: &[],
                    compilation_options: Default::default(),
                },
                primitive: Default::default(),
                depth_stencil: None,
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &module,
                    entry_point: Some(entry),
                    targets: &[Some(wgpu::ColorTargetState {
                        format,
                        blend,
                        write_mask: wgpu::ColorWrites::ALL,
                    })],
                    compilation_options: Default::default(),
                }),
                multiview_mask: None,
                cache: None,
            })
        };
        Self {
            pipelines: [
                pipeline("screen", screen, None),
                pipeline("still", STILL_FORMAT, None),
                pipeline("add", ARTBOARD_FORMAT, Some(wgpu::BlendState::ADDITIVE)),
            ],
            params: std::array::from_fn(|_| ctx.uniform(&Params::default())),
            sampler: ctx.sampler(true),
        }
    }

    /// Draw `source` into `target`. Each `Out` has its own uniform, so use each once per submit.
    pub fn draw(
        &self,
        ctx: &Context,
        encoder: &mut wgpu::CommandEncoder,
        out: Out,
        source: &wgpu::TextureView,
        target: &wgpu::TextureView,
        params: Params,
        clear: bool,
    ) {
        let i = out as usize;
        ctx.queue.write_buffer(&self.params[i], 0, bytemuck::bytes_of(&params));
        let pipeline = &self.pipelines[i];
        let group = ctx.bind(
            &pipeline.get_bind_group_layout(0),
            &[(0, source.res()), (1, self.sampler.res()), (2, self.params[i].res())],
        );
        let mut pass = crate::pass(encoder, target, clear.then_some([0.0, 0.0, 0.0, 1.0]));
        pass.set_pipeline(pipeline);
        pass.set_bind_group(0, &group, &[]);
        pass.draw(0..3, 0..1);
    }
}

/// The artboard fit into `screen`, centred: x, y, width, height in pixels.
pub fn letterbox([width, height]: [u32; 2], [screen_width, screen_height]: [u32; 2]) -> [f32; 4] {
    let scale = (screen_width as f32 / width as f32).min(screen_height as f32 / height as f32);
    let (w, h) = (width as f32 * scale, height as f32 * scale);
    [0.5 * (screen_width as f32 - w), 0.5 * (screen_height as f32 - h), w, h]
}

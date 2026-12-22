//! Raymarch: 3D signed distance functions, marched per pixel in a fragment shader.
//! The same Rust as `fragment`; all the difference is in `render.wgsl`.

use genuary::{here, pass, wgpu, Config, Context, Resource, Sketch};

pub struct Day {
    pipeline: wgpu::RenderPipeline,
    group: wgpu::BindGroup,
}

impl Sketch for Day {
    fn config() -> Config {
        Config { duration: Some(10.0), ..Default::default() }
    }

    fn new(ctx: &Context) -> Self {
        let pipeline = ctx.render_pipeline(&ctx.shader(here!("render.wgsl")), None);
        let group = ctx.bind(&pipeline.get_bind_group_layout(0), &[(0, ctx.frame_buffer.res())]);
        Self { pipeline, group }
    }

    fn render(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder) {
        let mut pass = pass(encoder, &ctx.artboard.view, None);
        pass.set_pipeline(&self.pipeline);
        pass.set_bind_group(0, &self.group, &[]);
        pass.draw(0..3, 0..1);
    }
}

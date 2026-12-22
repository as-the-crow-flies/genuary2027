//! Fragment: all the work in one fragment shader, once per pixel (as on Shadertoy).
//! For pictures that are a function of position and time: fields, patterns, 2D SDFs.

use genuary::{here, pass, wgpu, Config, Context, Resource, Sketch};

pub struct Day {
    pipeline: wgpu::RenderPipeline,
    group: wgpu::BindGroup,
}

impl Sketch for Day {
    fn config() -> Config {
        // A seamless loop of 8 seconds: `frame.phase` goes 0 → 1.
        Config { duration: Some(8.0), ..Default::default() }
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

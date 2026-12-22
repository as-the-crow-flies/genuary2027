//! Particles: a compute shader moves them (`simulate.wgsl`), a render pass draws each as a
//! soft dot (`render.wgsl`), over a fade that leaves trails (`fade.wgsl`).

use genuary::{dispatch, here, pass, wgpu, Config, Context, Resource, Sketch};

/// Must match `COUNT` in simulate.wgsl.
const COUNT: u32 = 65536;
/// Bytes per particle: `struct Particle` in simulate.wgsl.
const STRIDE: u64 = 16;

pub struct Day {
    particles: wgpu::Buffer,
    step: wgpu::ComputePipeline,
    step_group: wgpu::BindGroup,
    /// No bindings: its layout is empty.
    fade: wgpu::RenderPipeline,
    draw: wgpu::RenderPipeline,
    draw_group: wgpu::BindGroup,
}

impl Sketch for Day {
    fn config() -> Config {
        Config { seconds: 12.0, ..Default::default() }
    }

    fn new(ctx: &Context) -> Self {
        let particles = ctx.storage(COUNT as u64 * STRIDE);
        let simulate = ctx.shader(here!("simulate.wgsl"));
        let init = ctx.compute_pipeline(&simulate, "init");
        let step = ctx.compute_pipeline(&simulate, "step");
        let fade = ctx.render_pipeline(&ctx.shader(here!("fade.wgsl")), Some(wgpu::BlendState::ALPHA_BLENDING));
        let draw = ctx.render_pipeline(&ctx.shader(here!("render.wgsl")), Some(wgpu::BlendState::ADDITIVE));

        let group = |layout: wgpu::BindGroupLayout| ctx.bind(&layout, &[(0, ctx.frame_buffer.res()), (1, particles.res())]);
        let init_group = group(init.get_bind_group_layout(0));
        let step_group = group(step.get_bind_group_layout(0));
        let draw_group = group(draw.get_bind_group_layout(0));

        // Place them, and start from black.
        let mut encoder = ctx.device.create_command_encoder(&Default::default());
        dispatch(&mut encoder, &init, &init_group, [COUNT / 64, 1, 1]);
        pass(&mut encoder, &ctx.artboard.view, Some([0.0, 0.0, 0.0, 1.0]));
        ctx.queue.submit([encoder.finish()]);

        Self { particles, step, step_group, fade, draw, draw_group }
    }

    /// After a shader edit, carry on with the particles where they were.
    fn reloaded(&mut self, ctx: &Context, old: Self) {
        let mut encoder = ctx.device.create_command_encoder(&Default::default());
        encoder.copy_buffer_to_buffer(&old.particles, 0, &self.particles, 0, None);
        ctx.queue.submit([encoder.finish()]);
    }

    fn update(&mut self, _ctx: &Context, encoder: &mut wgpu::CommandEncoder) {
        dispatch(encoder, &self.step, &self.step_group, [COUNT / 64, 1, 1]);
    }

    fn render(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder) {
        let mut pass = pass(encoder, &ctx.artboard.view, None);
        pass.set_pipeline(&self.fade);
        pass.draw(0..3, 0..1);
        pass.set_pipeline(&self.draw);
        pass.set_bind_group(0, &self.draw_group, &[]);
        pass.draw(0..6, 0..COUNT); // a quad per particle
    }
}

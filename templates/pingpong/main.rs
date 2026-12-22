//! Ping-pong: a simulation on a grid, in two textures that take turns being read and
//! written. Here: reaction-diffusion (Gray-Scott), at half the artboard's size.
//!
//! A simulation like this wants fixed steps, not `dt`-sized ones: it keeps the time it
//! still owes and runs as many whole steps as fit, `RATE` a second, at any refresh rate.

use genuary::{dispatch, here, pass, wgpu, Context, PingPong, Resource, Sketch, Texture};

/// Simulation steps per second.
const RATE: f32 = 600.0;
/// At most this many steps a frame, so a slow phone slows down instead of falling behind.
const MAX_STEPS: u32 = 24;

pub struct Day {
    state: PingPong<Texture>,
    size: [u32; 2],
    step: wgpu::ComputePipeline,
    step_groups: [wgpu::BindGroup; 2],
    draw: wgpu::RenderPipeline,
    draw_groups: [wgpu::BindGroup; 2],
    /// Seconds of simulation still to run.
    owed: f32,
}

impl Sketch for Day {
    fn new(ctx: &Context) -> Self {
        let size = ctx.config.size.map(|side| side / 2);
        let state = PingPong::new(|| ctx.texture(size, wgpu::TextureFormat::Rgba16Float));
        let simulate = ctx.shader(here!("simulate.wgsl"));
        let init = ctx.compute_pipeline(&simulate, "init");
        let step = ctx.compute_pipeline(&simulate, "step");
        let draw = ctx.render_pipeline(&ctx.shader(here!("render.wgsl")), None);
        let sampler = ctx.sampler(true);

        let step_layout = step.get_bind_group_layout(0);
        let step_groups = state.pairs(|read, write| {
            ctx.bind(&step_layout, &[(0, ctx.frame_buffer.res()), (1, read.res()), (2, write.res())])
        });
        let draw_layout = draw.get_bind_group_layout(0);
        let draw_groups = state.pairs(|read, _| ctx.bind(&draw_layout, &[(0, ctx.frame_buffer.res()), (1, read.res()), (3, sampler.res())]));

        let init_group = ctx.bind(&init.get_bind_group_layout(0), &[(0, ctx.frame_buffer.res()), (2, state.read().res())]);
        let mut encoder = ctx.device.create_command_encoder(&Default::default());
        dispatch(&mut encoder, &init, &init_group, groups(size));
        ctx.queue.submit([encoder.finish()]);

        Self { state, size, step, step_groups, draw, draw_groups, owed: 0.0 }
    }

    /// After a shader edit, carry on from where the simulation was.
    fn reloaded(&mut self, ctx: &Context, old: Self) {
        let (from, to) = (&old.state.read().texture, &self.state.read().texture);
        let mut encoder = ctx.device.create_command_encoder(&Default::default());
        encoder.copy_texture_to_texture(from.as_image_copy(), to.as_image_copy(), to.size());
        ctx.queue.submit([encoder.finish()]);
        self.owed = old.owed;
    }

    fn update(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder) {
        self.owed += ctx.frame.dt * RATE;
        let steps = (self.owed as u32).min(MAX_STEPS);
        self.owed = (self.owed - steps as f32).min(1.0);
        for _ in 0..steps {
            dispatch(encoder, &self.step, &self.step_groups[self.state.index()], groups(self.size));
            self.state.swap();
        }
    }

    fn render(&mut self, ctx: &Context, encoder: &mut wgpu::CommandEncoder) {
        let mut pass = pass(encoder, &ctx.artboard.view, None);
        pass.set_pipeline(&self.draw);
        pass.set_bind_group(0, &self.draw_groups[self.state.index()], &[]);
        pass.draw(0..3, 0..1);
    }
}

/// 8 × 8 tiles over the grid.
fn groups(size: [u32; 2]) -> [u32; 3] {
    [size[0].div_ceil(8), size[1].div_ceil(8), 1]
}

//! A day: one shader, `days/07.wgsl`, that draws the artboard (with `shaders/render.wgsl`).

use std::cell::Cell;

use crate::gpu::{compute, draw, Gpu, FORMAT};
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
    pub clicks: u32,
    /// `Scene::draw` fills it in.
    pub dt: f32,
    pub _pad: [u32; 3],
}

impl Frame {
    pub fn new(seed: u32, size: [u32; 2]) -> Self {
        Self {
            size: size.map(|side| side as f32),
            pointer: [-1.0; 2],
            time: 0.0,
            seed,
            down: 0,
            clicks: 0,
            dt: 0.0,
            _pad: [0; 3],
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
    update: wgpu::ComputePipeline,
    update_group: wgpu::BindGroup,
    /// The day's `SceneState`, and where `update_scene` leaves the next one.
    state: wgpu::Buffer,
    next_state: wgpu::Buffer,
    /// `time` of the last picture.
    last: Cell<f32>,
    measure: wgpu::RenderPipeline,
    measure_group: wgpu::BindGroup,
    look: wgpu::RenderPipeline,
    paint: wgpu::RenderPipeline,
    smooth: wgpu::RenderPipeline,
    pictures: Pictures,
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
        let update = gpu.compute(&module, "update_pass");
        let measure = gpu.pipeline(&module, "air_pass", &[FORMAT], None);
        let look = gpu.pipeline(&module, "look_pass", &[FORMAT; 3], None);
        let paint = gpu.pipeline(&module, "paint_pass", &[FORMAT], None);
        let smooth = gpu.pipeline(&module, "smooth_pass", &[FORMAT], None);
        let frame = gpu.uniform(size_of::<Frame>());
        let state = gpu.buffer(STATE, wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST);
        let next_state = gpu.buffer(STATE, wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC);
        let update_group = gpu.bind(
            &update.get_bind_group_layout(0),
            &[&frame, &state, &next_state].map(|buffer| buffer.as_entire_binding()),
        );
        let both = [&frame, &state].map(|buffer| buffer.as_entire_binding());
        let measure_group = gpu.bind(&measure.get_bind_group_layout(0), &both);
        let sound = sounds.then(|| Sound::new(gpu, &module, &both));
        let pictures = Pictures::new(gpu, size, &both, [&look, &paint, &smooth]);
        Ok(Self {
            update,
            update_group,
            state,
            next_state,
            last: Cell::new(0.0),
            measure,
            measure_group,
            look,
            paint,
            smooth,
            pictures,
            frame,
            sound,
            seconds,
        })
    }

    /// Draw at another size from now on.
    pub fn resize(&mut self, gpu: &Gpu, size: [u32; 2]) {
        let both = [&self.frame, &self.state].map(|buffer| buffer.as_entire_binding());
        self.pictures = Pictures::new(gpu, size, &both, [&self.look, &self.paint, &self.smooth]);
    }

    pub fn has_sound(&self) -> bool {
        self.sound.is_some()
    }

    /// Make the samples of `block`, and hand them to `then` when they are here. `frame` is the last
    /// one drawn.
    pub fn listen(&self, gpu: &Gpu, frame: &Frame, block: Listen, then: impl FnOnce(&[f32]) + wgpu::WasmNotSend + 'static) {
        if let Some(sound) = &self.sound {
            gpu.queue.write_buffer(&self.frame, 0, bytemuck::bytes_of(frame));
            sound.make(gpu, block, then);
        }
    }

    pub fn draw(&self, gpu: &Gpu, frame: &Frame, target: &wgpu::TextureView) {
        let dt = (frame.time - self.last.replace(frame.time)).max(0.0);
        gpu.queue.write_buffer(&self.frame, 0, bytemuck::bytes_of(&Frame { dt, ..*frame }));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        if frame.time == 0.0 {
            encoder.clear_buffer(&self.state, 0, None);
        }
        compute(&mut encoder, &self.update, &self.update_group);
        encoder.copy_buffer_to_buffer(&self.next_state, 0, &self.state, 0, STATE);
        let Pictures { air, stored, painted, look_group, paint_group, smooth_group } = &self.pictures;
        draw(&mut encoder, &[air], &self.measure, &self.measure_group, false);
        draw(&mut encoder, &stored.each_ref(), &self.look, look_group, false);
        draw(&mut encoder, &[painted], &self.paint, paint_group, false);
        draw(&mut encoder, &[target], &self.smooth, smooth_group, false);
        gpu.queue.submit([encoder.finish()]);
    }
}

/// Room for the day's `SceneState`, in bytes.
const STATE: u64 = 1 << 16;

/// `TILE` in `shaders/render.wgsl`.
const TILE: u32 = 8;

/// What the passes leave for the next, at one size.
struct Pictures {
    /// How far there is only air, for every `TILE` x `TILE` pixels.
    air: wgpu::TextureView,
    /// What the camera sees: `Stored` in `shaders/render.wgsl`.
    stored: [wgpu::TextureView; 3],
    painted: wgpu::TextureView,
    look_group: wgpu::BindGroup,
    paint_group: wgpu::BindGroup,
    smooth_group: wgpu::BindGroup,
}

impl Pictures {
    /// `both`: the frame and the state, bindings 0 and 1.
    fn new(gpu: &Gpu, size: [u32; 2], both: &[wgpu::BindingResource], [look, paint, smooth]: [&wgpu::RenderPipeline; 3]) -> Self {
        let air = gpu.artboard(size.map(|side| side.div_ceil(TILE)));
        let stored = [(); 3].map(|_| gpu.artboard(size));
        let painted = gpu.artboard(size);
        let mut all = both.to_vec();
        all.push(wgpu::BindingResource::TextureView(&air));
        let look_group = gpu.bind(&look.get_bind_group_layout(0), &all);
        all.extend(stored.iter().map(wgpu::BindingResource::TextureView));
        let paint_group = gpu.bind(&paint.get_bind_group_layout(0), &all);
        all.push(wgpu::BindingResource::TextureView(&painted));
        let smooth_group = gpu.bind(&smooth.get_bind_group_layout(0), &all);
        Self { air, stored, painted, look_group, paint_group, smooth_group }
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::gpu::SIZE;
    use crate::record::Stills;

    /// In the template: a click drops a ball there, it stays, and starting again takes it away.
    #[test]
    fn remembers_a_click() {
        let adapter = pollster::block_on(wgpu::Instance::default().request_adapter(&Default::default())).unwrap();
        let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
        let gpu = Gpu { device, queue };
        let scene = Scene::new(&gpu, "00", SIZE).unwrap();
        let stills = Stills::new(&gpu);
        let frame = Frame { pointer: [540.0, 900.0], ..Frame::new(1, SIZE) };
        // How red it is there, always at the same moment of the 8 seconds, as a light moves.
        let red = |time, clicks| stills.render(&gpu, &scene, Frame { time, clicks, ..frame }, 1)[4 * (870 * 1080 + 540)] as i32;
        let floor = red(0.0, 0);
        assert!((red(8.0, 0) - floor).abs() < 5);
        red(16.0, 1);
        let ball = red(24.0, 1);
        assert!(ball > floor + 20, "no ball: {floor}, then {ball}");
        assert!((red(32.0, 1) - ball).abs() < 5, "it did not stay");
        assert!((red(0.0, 0) - floor).abs() < 5, "it is still there");
    }
}

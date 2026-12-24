//! A day's `sound()` (`shaders/sound.wgsl`): the GPU makes the samples, a block at a time.

use std::sync::{Arc, Mutex};

use crate::gpu::{compute, Gpu};

/// Samples per second. Must match `shaders/sound.wgsl`.
pub const RATE: u32 = 48_000;
/// The most samples in a block.
pub const MAX: u32 = 16_384;

/// Must match `Listen` in `shaders/sound.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Default, bytemuck::Pod, bytemuck::Zeroable)]
pub struct Listen {
    /// The number of the first sample, since the day began.
    pub start: u32,
    pub count: u32,
    /// From `time` of the frame to the first sample, in seconds.
    pub ahead: f32,
    pub _pad: u32,
}

impl Listen {
    /// `count` samples from number `start` on, with a frame at `time`.
    pub fn new(start: u32, count: u32, time: f32) -> Self {
        let ahead = (start as f64 / RATE as f64 - time as f64) as f32;
        Self { start, count, ahead, _pad: 0 }
    }
}

pub struct Sound {
    pipeline: wgpu::ComputePipeline,
    group: wgpu::BindGroup,
    listen: wgpu::Buffer,
    samples: wgpu::Buffer,
    /// To read samples back with; those not in use.
    spare: Arc<Mutex<Vec<wgpu::Buffer>>>,
}

impl Sound {
    /// `scene`: the resources for bindings 0 and 1, the frame and the state.
    pub fn new(gpu: &Gpu, module: &wgpu::ShaderModule, scene: &[wgpu::BindingResource]) -> Self {
        let pipeline = gpu.compute(module, "sound_pass");
        let storage = wgpu::BufferUsages::STORAGE;
        let listen = gpu.uniform(size_of::<Listen>());
        let samples = gpu.buffer(8 * MAX as u64, storage | wgpu::BufferUsages::COPY_SRC);
        let buffers = [&listen, &samples].map(|buffer| buffer.as_entire_binding());
        let group = gpu.bind(&pipeline.get_bind_group_layout(0), &[scene, &buffers].concat());
        Self {
            pipeline,
            group,
            listen,
            samples,
            spare: Default::default(),
        }
    }

    /// Make the samples of `block` (at most `MAX`), and hand them to `then` when they are here:
    /// left, right, left, right...
    pub fn make(&self, gpu: &Gpu, block: Listen, then: impl FnOnce(&[f32]) + wgpu::WasmNotSend + 'static) {
        let size = 8 * block.count as u64;
        let spare = self.spare.lock().unwrap().pop();
        let back = spare.unwrap_or_else(|| gpu.buffer(8 * MAX as u64, wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST));

        gpu.queue.write_buffer(&self.listen, 0, bytemuck::bytes_of(&block));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        compute(&mut encoder, &self.pipeline, &self.group);
        encoder.copy_buffer_to_buffer(&self.samples, 0, &back, 0, size);
        gpu.queue.submit([encoder.finish()]);

        let spare = self.spare.clone();
        let buffer = back.clone();
        back.map_async(wgpu::MapMode::Read, 0..size, move |result| {
            if result.is_err() {
                return;
            }
            {
                let view = buffer.get_mapped_range(0..size).expect("mapped");
                then(bytemuck::cast_slice(&view));
            }
            buffer.unmap();
            spare.lock().unwrap().push(buffer);
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::gpu::SIZE;
    use crate::scene::{Frame, Scene};

    /// What the template's sound costs the GPU. `cargo test -r -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn cost() {
        let adapter = pollster::block_on(wgpu::Instance::default().request_adapter(&Default::default())).unwrap();
        let (device, queue) = pollster::block_on(adapter.request_device(&Default::default())).unwrap();
        let gpu = Gpu { device, queue };
        let scene = Scene::new(&gpu, "00", SIZE).unwrap();
        for count in [MAX, 800] {
            let blocks = 5 * RATE / count;
            let start = std::time::Instant::now();
            for i in 0..blocks {
                let block = Listen::new(i * count, count, 0.0);
                scene.listen(&gpu, &Frame::new(1, SIZE), block, |samples| assert!(samples.iter().all(|x| x.abs() <= 1.0)));
                gpu.device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
            }
            let ms = 1000.0 * start.elapsed().as_secs_f64();
            println!("blocks of {count}: {:.1} ms per second of sound, {:.2} ms per block", ms / 5.0, ms / blocks as f64);
        }
    }
}

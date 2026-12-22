//! A day's `sound()` (`shaders/sound.wgsl`): the GPU makes the samples, a block at a time.

use std::sync::{Arc, Mutex};

use crate::gpu::Gpu;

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
    /// Since the block before.
    pub clicks: u32,
    pub _pad: u32,
}

pub struct Sound {
    pipeline: wgpu::ComputePipeline,
    group: wgpu::BindGroup,
    listen: wgpu::Buffer,
    /// What the sound remembers between blocks. More than any day needs.
    kept: wgpu::Buffer,
    lines: wgpu::Buffer,
    samples: wgpu::Buffer,
    /// To read samples back with; those not in use.
    spare: Arc<Mutex<Vec<wgpu::Buffer>>>,
}

impl Sound {
    /// `scene`: the resources for bindings 0, 1 and 2, as for `second_pass`.
    pub fn new(gpu: &Gpu, module: &wgpu::ShaderModule, scene: [wgpu::BindingResource; 3]) -> Self {
        let pipeline = gpu.device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("sound_pass"),
            layout: None,
            module,
            entry_point: Some("sound_pass"),
            compilation_options: Default::default(),
            cache: None,
        });
        let storage = wgpu::BufferUsages::STORAGE;
        let listen = gpu.uniform(size_of::<Listen>());
        let kept = gpu.buffer(1 << 16, storage);
        let lines = gpu.buffer(4 * 262_144, storage);
        let samples = gpu.buffer(8 * MAX as u64, storage | wgpu::BufferUsages::COPY_SRC);
        let group = group(gpu, &pipeline, scene, [&listen, &kept, &lines, &samples]);
        Self {
            pipeline,
            group,
            listen,
            kept,
            lines,
            samples,
            spare: Default::default(),
        }
    }

    pub fn rebind(&mut self, gpu: &Gpu, scene: [wgpu::BindingResource; 3]) {
        self.group = group(gpu, &self.pipeline, scene, [&self.listen, &self.kept, &self.lines, &self.samples]);
    }

    /// Make the samples of `block` (at most `MAX`), and hand them to `then` when they are here:
    /// left, right, left, right...
    pub fn make(&self, gpu: &Gpu, block: Listen, then: impl FnOnce(&[f32]) + wgpu::WasmNotSend + 'static) {
        let size = 8 * block.count as u64;
        let spare = self.spare.lock().unwrap().pop();
        let back = spare.unwrap_or_else(|| gpu.buffer(8 * MAX as u64, wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST));

        gpu.queue.write_buffer(&self.listen, 0, bytemuck::bytes_of(&block));
        let mut encoder = gpu.device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_compute_pass(&Default::default());
            pass.set_pipeline(&self.pipeline);
            pass.set_bind_group(0, &self.group, &[]);
            pass.dispatch_workgroups(1, 1, 1);
        }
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

fn group(gpu: &Gpu, pipeline: &wgpu::ComputePipeline, scene: [wgpu::BindingResource; 3], buffers: [&wgpu::Buffer; 4]) -> wgpu::BindGroup {
    let buffers = buffers.map(|buffer| buffer.as_entire_binding());
    gpu.bind(&pipeline.get_bind_group_layout(0), &[scene.as_slice(), &buffers].concat())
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
                let block = Listen { start: i * count, count, ..Default::default() };
                scene.listen(&gpu, &Frame::new(1, SIZE), block, |samples| assert!(samples.iter().all(|x| x.abs() <= 1.0)));
                gpu.device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
            }
            let ms = 1000.0 * start.elapsed().as_secs_f64();
            println!("blocks of {count}: {:.1} ms per second of sound, {:.2} ms per block", ms / 5.0, ms / blocks as f64);
        }
    }
}

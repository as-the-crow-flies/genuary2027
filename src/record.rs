//! Natively: frames from the GPU into `ffmpeg`, for stills and video. No window needed.

use std::io::Write;
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};

use crate::app::{Record, FPS};
use crate::finish::{Finish, Out, Params, STILL_FORMAT};
use crate::gpu::{Gpu, SIZE};
use crate::scene::{Frame, Scene};
use crate::sound::{Listen, RATE};

/// With `--blur`, the sub-frames span this much of a frame (180°, as on a film camera).
const SHUTTER: f32 = 0.5;

/// Record `day` to `out/07.mp4`, each frame exactly `1 / FPS` after the last. One loop
/// goes before it, so that it starts with what the end leaves behind.
pub fn record(gpu: &Gpu, day: &str, seed: u32, record: &Record) {
    let small = [16; 2]; // nobody sees the first loop
    let mut scene = Scene::new(gpu, day, small).unwrap_or_else(|error| panic!("{error}"));
    let start = (scene.seconds * FPS).round() as u32;
    let unseen = gpu.artboard(small);
    for index in 0..start {
        let time = index as f32 / FPS;
        scene.draw(gpu, &Frame { time, ..Frame::new(seed, small) }, &unseen);
    }
    scene.resize(gpu, SIZE);

    let stills = Stills::new(gpu);
    let mut video = Video::new(format!("out/{day}.mp4").as_ref(), FPS);
    let frames = (record.seconds.unwrap_or(scene.seconds) * FPS).round() as u32;
    for index in start..start + frames {
        let time = index as f32 / FPS;
        let pixels = stills.render(gpu, &scene, Frame { time, ..Frame::new(seed, SIZE) }, record.blur.max(1));
        // After the picture: what that added to the scene can be heard from here on.
        video.sound.extend(hear(gpu, &scene, seed, index));
        video.push(&pixels);
    }
    video.finish();
}

/// The samples during frame `index`, waiting for the GPU. None for a day without sound.
fn hear(gpu: &Gpu, scene: &Scene, seed: u32, index: u32) -> Vec<f32> {
    let count = RATE / FPS as u32;
    let frame = Frame { time: index as f32 / FPS, ..Frame::new(seed, SIZE) };
    let block = Listen::new(index * count, count, frame.time);
    let heard = Arc::new(Mutex::new(Vec::new()));
    let copy = heard.clone();
    scene.listen(gpu, &frame, block, move |samples| copy.lock().unwrap().extend_from_slice(samples));
    if scene.has_sound() {
        gpu.device.poll(wgpu::PollType::wait_indefinitely()).expect("GPU lost");
    }
    let samples = std::mem::take(&mut *heard.lock().unwrap());
    samples
}

/// Renders frames to 8 bits, and reads them back.
pub struct Stills {
    artboard: wgpu::TextureView,
    /// Sub-frames are added up here.
    sum: wgpu::TextureView,
    finish: Finish,
    target: wgpu::Texture,
    buffer: wgpu::Buffer,
    /// Bytes per row in `buffer`: copies need a multiple of 256.
    row: u32,
}

impl Stills {
    pub fn new(gpu: &Gpu) -> Self {
        let row = (SIZE[0] * 4).next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
        Self {
            artboard: gpu.artboard(SIZE),
            sum: gpu.artboard(SIZE),
            finish: Finish::new(gpu, STILL_FORMAT),
            target: gpu.texture(SIZE, STILL_FORMAT, wgpu::TextureUsages::COPY_SRC),
            buffer: gpu.device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("readback"),
                size: row as u64 * SIZE[1] as u64,
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            }),
            row,
        }
    }

    /// `frame`, as the average of `blur` sub-frames across the shutter.
    pub fn render(&self, gpu: &Gpu, scene: &Scene, frame: Frame, blur: u32) -> Vec<u8> {
        let gain = 1.0 / blur as f32;
        for k in 0..blur {
            let time = frame.time + SHUTTER / FPS * k as f32 * gain;
            scene.draw(gpu, &Frame { time, ..frame }, &self.artboard);
            let out = if k == 0 { Out::Set } else { Out::Add };
            self.finish.draw(gpu, out, &self.artboard, &self.sum, Params::default());
        }
        let noise = (frame.time * FPS).round() as u32;
        let target = self.target.create_view(&Default::default());
        self.finish.draw(gpu, Out::Still, &self.sum, &target, Params { gain, noise, ..Default::default() });
        self.read(gpu)
    }

    /// Copy `target` to the CPU, waiting for the GPU: RGBA, 8 bits, rows without padding.
    fn read(&self, Gpu { device, queue }: &Gpu) -> Vec<u8> {
        let [width, height] = SIZE;
        let mut encoder = device.create_command_encoder(&Default::default());
        encoder.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: &self.target,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: &self.buffer,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(self.row),
                    rows_per_image: None,
                },
            },
            wgpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
        );
        queue.submit([encoder.finish()]);
        self.buffer.map_async(wgpu::MapMode::Read, .., |result| result.expect("could not read the frame back"));
        device.poll(wgpu::PollType::wait_indefinitely()).expect("GPU lost");

        let mut pixels = Vec::with_capacity((width * height * 4) as usize);
        {
            let view = self.buffer.get_mapped_range(..).expect("mapped");
            for row in view.chunks(self.row as usize) {
                pixels.extend_from_slice(&row[..(width * 4) as usize]);
            }
        }
        self.buffer.unmap();
        pixels
    }
}

/// `ffmpeg`, reading raw RGBA frames from its stdin.
fn ffmpeg(fps: f32, output: &[&str]) -> Child {
    let size = format!("{}x{}", SIZE[0], SIZE[1]);
    let fps = fps.to_string();
    let mut args = vec!["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", &size, "-framerate", &fps, "-i", "-"];
    args.extend_from_slice(output);
    Command::new("ffmpeg")
        .args(&args)
        .stdin(Stdio::piped())
        .spawn()
        .expect("could not start ffmpeg: install it (brew install ffmpeg)")
}

/// A PNG or JPEG, by the extension of `path`.
pub fn save_still(path: &Path, pixels: &[u8]) {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).ok();
    }
    let path = path.to_string_lossy();
    let mut child = ffmpeg(1.0, &["-frames:v", "1", "-q:v", "2", &path]);
    child.stdin.take().unwrap().write_all(pixels).unwrap();
    if child.wait().is_ok_and(|status| status.success()) {
        log::info!("saved {path}");
    }
}

/// An H.264 video, as Instagram wants it: yuv420p, `faststart`, and AAC sound.
pub struct Video {
    child: Child,
    path: String,
    /// Left, right, left, right... Added at the end.
    pub sound: Vec<f32>,
}

impl Video {
    pub fn new(path: &Path, fps: f32) -> Self {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).ok();
        }
        let path = path.to_string_lossy().to_string();
        let child = ffmpeg(
            fps,
            &["-c:v", "libx264", "-preset", "slow", "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", &path],
        );
        Self { child, path, sound: Vec::new() }
    }

    pub fn push(&mut self, pixels: &[u8]) {
        self.child.stdin.as_mut().unwrap().write_all(pixels).expect("ffmpeg stopped");
    }

    pub fn finish(mut self) {
        drop(self.child.stdin.take());
        if self.child.wait().is_ok_and(|status| status.success()) && (self.sound.is_empty() || self.add_sound().is_ok()) {
            log::info!("saved {}", self.path);
        }
    }

    /// Into the finished video, without encoding the picture again.
    fn add_sound(&self) -> std::io::Result<()> {
        let [raw, silent] = ["f32", "silent.mp4"].map(|end| Path::new(&self.path).with_extension(end));
        std::fs::write(&raw, bytemuck::cast_slice(&self.sound))?;
        std::fs::rename(&self.path, &silent)?;
        let status = Command::new("ffmpeg")
            .args(["-y", "-loglevel", "error", "-f", "f32le", "-ar", &RATE.to_string(), "-ac", "2", "-i"])
            .arg(&raw)
            .arg("-i")
            .arg(&silent)
            .args(["-map", "1:v", "-map", "0:a", "-c:v", "copy", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", &self.path])
            .status()?;
        if !status.success() {
            log::error!("ffmpeg could not add the sound: the video is in {}", silent.display());
            return Err(std::io::ErrorKind::Other.into());
        }
        std::fs::remove_file(raw)?;
        std::fs::remove_file(silent)
    }
}

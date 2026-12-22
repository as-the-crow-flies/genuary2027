//! The window, the input and the frame loop. A sketch doesn't see any of this: it gets a
//! `Context` and its `Frame`.

use std::sync::Arc;

use winit::application::ApplicationHandler;
use winit::event::{ElementState, KeyEvent, MouseButton, TouchPhase, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoop};
use winit::keyboard::{KeyCode, PhysicalKey};
use winit::window::{Window, WindowId};

use crate::clock::Clock;
use crate::finish::{letterbox, Finish, Out, Params};
use crate::kit::{texture, usage};
use crate::{Context, Frame, Sketch, ARTBOARD_FORMAT};

/// How to run a sketch.
#[derive(Clone, Debug)]
pub struct Options {
    pub seed: u32,
    /// Natively: record a video instead of running live.
    pub record: Option<Record>,
}

#[derive(Clone, Debug)]
pub struct Record {
    /// Seconds; by default one loop, or `Config::seconds`.
    pub seconds: Option<f32>,
    /// Sub-frames per frame, added up across the shutter: motion blur. 1 is none.
    pub blur: u32,
}

impl Default for Options {
    fn default() -> Self {
        Self { seed: 1, record: None }
    }
}

/// With `--blur`, the sub-frames span this much of a frame (180°, as on a film camera).
#[cfg(not(target_arch = "wasm32"))]
const SHUTTER: f32 = 0.5;

/// Open a window and run sketch `S`, called `name` (`07`, `particles`).
pub fn run<S: Sketch>(name: &str, options: Options) {
    let future = start::<S>(name.to_string(), options);
    #[cfg(not(target_arch = "wasm32"))]
    pollster::block_on(future);
    #[cfg(target_arch = "wasm32")]
    wasm_bindgen_futures::spawn_local(future);
}

type Gpu = (wgpu::Instance, wgpu::Adapter, wgpu::Device, wgpu::Queue);

async fn start<S: Sketch>(name: String, options: Options) {
    let instance = wgpu::Instance::default();
    let adapter = instance
        .request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            ..Default::default()
        })
        .await
        .expect("No GPU adapter found. On the web, use a browser with WebGPU support.");
    let (device, queue) = adapter
        .request_device(&wgpu::DeviceDescriptor {
            label: Some("device"),
            // WebGPU's defaults, natively too: what runs here runs on a phone.
            required_limits: wgpu::Limits::default(),
            ..Default::default()
        })
        .await
        .expect("Could not create a GPU device");

    let event_loop = EventLoop::new().unwrap();
    #[allow(unused_mut)]
    let mut runner = Runner::<S> {
        gpu: Some((instance, adapter, device, queue)),
        name,
        options,
        state: None,
    };
    #[cfg(not(target_arch = "wasm32"))]
    event_loop.run_app(&mut runner).unwrap();
    #[cfg(target_arch = "wasm32")]
    winit::platform::web::EventLoopExtWebSys::spawn_app(event_loop, runner);
}

struct Runner<S: Sketch> {
    /// The GPU, until the window exists.
    gpu: Option<Gpu>,
    name: String,
    options: Options,
    state: Option<State<S>>,
}

struct State<S: Sketch> {
    #[cfg_attr(target_arch = "wasm32", allow(dead_code))]
    name: String,
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    surface_config: wgpu::SurfaceConfiguration,
    ctx: Context,
    sketch: S,
    finish: Finish,
    clock: Clock,
    /// The pointer, in window pixels.
    pointer: Option<[f32; 2]>,
    down: bool,
    /// Show what Instagram's grid crops away (`O`).
    overlay: bool,
    #[cfg(not(target_arch = "wasm32"))]
    native: Native,
}

/// What only runs natively: hot reload, stills and recording.
#[cfg(not(target_arch = "wasm32"))]
struct Native {
    /// Every shader file, and when it last changed.
    watch: Vec<(String, Option<std::time::SystemTime>)>,
    readback: crate::record::Readback,
    recording: Option<Recording>,
}

#[cfg(not(target_arch = "wasm32"))]
struct Recording {
    video: crate::record::Video,
    frames: u32,
    blur: u32,
    /// Where sub-frames are added up, with `--blur`.
    sum: crate::Texture,
}

impl<S: Sketch> ApplicationHandler for Runner<S> {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        let Some((instance, adapter, device, queue)) = self.gpu.take() else {
            return;
        };
        let config = S::config();

        #[allow(unused_mut)]
        let mut attributes = Window::default_attributes().with_title(format!("genuary {}", self.name));
        #[cfg(not(target_arch = "wasm32"))]
        {
            // At most 800 points on a side: the artboard is scaled down to fit.
            let scale = (800.0 / config.size[0].max(config.size[1]) as f64).min(1.0);
            let size = winit::dpi::LogicalSize::new(config.size[0] as f64 * scale, config.size[1] as f64 * scale);
            attributes = attributes.with_inner_size(size);
        }
        #[cfg(target_arch = "wasm32")]
        {
            use winit::platform::web::WindowAttributesExtWebSys;
            attributes = attributes.with_canvas(Some(crate::web::canvas()));
        }
        let window = Arc::new(event_loop.create_window(attributes).unwrap());

        let surface = instance.create_surface(window.clone()).unwrap();
        let capabilities = surface.get_capabilities(&adapter);
        // Not sRGB: `finish.wgsl` encodes, and dithers, itself.
        let format = capabilities
            .formats
            .iter()
            .copied()
            .find(|format| format.remove_srgb_suffix() == *format)
            .unwrap_or(capabilities.formats[0]);
        let size = window.inner_size();
        let surface_config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: size.width.max(1),
            height: size.height.max(1),
            present_mode: wgpu::PresentMode::AutoVsync,
            desired_maximum_frame_latency: 2,
            alpha_mode: capabilities.alpha_modes[0],
            view_formats: vec![],
            color_space: Default::default(),
        };
        surface.configure(&device, &surface_config);

        let frame_buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("frame"),
            size: size_of::<Frame>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let artboard = texture(&device, config.size, ARTBOARD_FORMAT, usage(ARTBOARD_FORMAT));
        let ctx = Context {
            #[cfg(not(target_arch = "wasm32"))]
            failed: Default::default(),
            device,
            queue,
            artboard,
            frame_buffer,
            frame: Frame {
                size: config.size.map(|side| side as f32),
                pointer: [-1.0; 2],
                seed: self.options.seed,
                fps: config.fps,
                duration: config.duration.unwrap_or(0.0),
                ..Default::default()
            },
            config,
        };
        ctx.queue.write_buffer(&ctx.frame_buffer, 0, bytemuck::bytes_of(&ctx.frame));

        let finish = Finish::new(&ctx, format);
        let sketch = S::new(&ctx);

        #[cfg(not(target_arch = "wasm32"))]
        let native = Native {
            watch: watch(),
            readback: crate::record::Readback::new(&ctx.device, config.size),
            recording: self.options.record.as_ref().map(|record| {
                let seconds = record.seconds.or(config.duration).unwrap_or(config.seconds);
                let path = std::path::PathBuf::from(format!("out/{}.mp4", self.name));
                Recording {
                    video: crate::record::Video::new(&path, config.size, config.fps),
                    frames: (seconds * config.fps).round() as u32,
                    blur: record.blur.max(1),
                    sum: texture(&ctx.device, config.size, ARTBOARD_FORMAT, usage(ARTBOARD_FORMAT)),
                }
            }),
        };

        window.request_redraw();
        self.state = Some(State {
            name: self.name.clone(),
            window,
            surface,
            surface_config,
            ctx,
            sketch,
            finish,
            clock: Clock::new(config.fps),
            pointer: None,
            down: false,
            overlay: false,
            #[cfg(not(target_arch = "wasm32"))]
            native,
        });
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _: WindowId, event: WindowEvent) {
        let Some(state) = &mut self.state else {
            return;
        };
        match event {
            WindowEvent::CloseRequested => event_loop.exit(),
            WindowEvent::Resized(size) => {
                state.surface_config.width = size.width.max(1);
                state.surface_config.height = size.height.max(1);
                state.surface.configure(&state.ctx.device, &state.surface_config);
                state.window.request_redraw();
            }
            WindowEvent::Occluded(false) => state.window.request_redraw(),
            WindowEvent::CursorMoved { position, .. } => state.pointer = Some([position.x as f32, position.y as f32]),
            WindowEvent::CursorLeft { .. } => state.pointer = None,
            WindowEvent::MouseInput {
                state: button,
                button: MouseButton::Left,
                ..
            } => state.down = button == ElementState::Pressed,
            WindowEvent::Touch(touch) => {
                state.pointer = Some([touch.location.x as f32, touch.location.y as f32]);
                state.down = matches!(touch.phase, TouchPhase::Started | TouchPhase::Moved);
            }
            WindowEvent::KeyboardInput {
                event:
                    KeyEvent {
                        physical_key: PhysicalKey::Code(key),
                        state: ElementState::Pressed,
                        repeat: false,
                        ..
                    },
                ..
            } => state.key(key, event_loop),
            WindowEvent::RedrawRequested => {
                #[cfg(not(target_arch = "wasm32"))]
                if state.native.recording.is_some() {
                    if !state.record_frame() {
                        event_loop.exit();
                    }
                    state.present();
                    state.window.request_redraw();
                    return;
                }
                state.live_frame();
                if state.present() {
                    state.window.request_redraw();
                }
            }
            _ => {}
        }
    }
}

impl<S: Sketch> State<S> {
    fn key(&mut self, key: KeyCode, #[allow(unused)] event_loop: &ActiveEventLoop) {
        match key {
            KeyCode::Space => self.clock.paused = !self.clock.paused,
            KeyCode::Period => {
                self.clock.paused = true;
                self.clock.step = true;
            }
            KeyCode::Digit0 => self.restart(),
            KeyCode::KeyN => {
                self.ctx.frame.seed = self.ctx.frame.seed.wrapping_mul(747796405).wrapping_add(2891336453) >> 12;
                #[cfg(target_arch = "wasm32")]
                crate::web::show_seed(self.ctx.frame.seed);
                log::info!("seed {}", self.ctx.frame.seed);
                self.restart();
            }
            KeyCode::KeyO => self.overlay = !self.overlay,
            #[cfg(not(target_arch = "wasm32"))]
            KeyCode::KeyS => self.save_still(),
            #[cfg(not(target_arch = "wasm32"))]
            KeyCode::Escape => event_loop.exit(),
            _ => {}
        }
    }

    /// From frame 0, with a new sketch.
    fn restart(&mut self) {
        self.ctx.frame.index = 0;
        self.write_frame(0.0, 1.0 / self.ctx.config.fps);
        self.sketch = S::new(&self.ctx);
    }

    /// Fill in `Frame` for the current index, at `time`, moving on by `dt`.
    fn write_frame(&mut self, time: f32, dt: f32) {
        let config = self.ctx.config;
        let pointer = self.pointer.map(|pointer| {
            let [x, y, w, h] = letterbox(config.size, [self.surface_config.width, self.surface_config.height]);
            [(pointer[0] - x) / w * config.size[0] as f32, (pointer[1] - y) / h * config.size[1] as f32]
        });
        let frame = &mut self.ctx.frame;
        frame.time = time;
        frame.dt = dt;
        frame.phase = config.duration.map_or(0.0, |duration| (frame.time / duration).fract());
        frame.pointer = pointer.unwrap_or([-1.0; 2]);
        frame.down = self.down as u32;
        self.ctx.queue.write_buffer(&self.ctx.frame_buffer, 0, bytemuck::bytes_of(frame));
    }

    /// Update and render with the real time since the last refresh, unless paused.
    fn live_frame(&mut self) {
        #[cfg(not(target_arch = "wasm32"))]
        self.hot_reload();
        let Some(dt) = self.clock.tick() else {
            return;
        };
        let time = if self.ctx.frame.index == 0 { 0.0 } else { self.ctx.frame.time + dt };
        self.write_frame(time, dt);
        let mut encoder = self.ctx.device.create_command_encoder(&Default::default());
        self.sketch.update(&self.ctx, &mut encoder);
        self.sketch.render(&self.ctx, &mut encoder);
        self.ctx.queue.submit([encoder.finish()]);
        self.ctx.frame.index += 1;

        #[cfg(not(target_arch = "wasm32"))]
        if self.ctx.frame.index % 15 == 0 || self.clock.paused {
            let paused = if self.clock.paused { " · paused" } else { "" };
            let Frame { index, seed, .. } = self.ctx.frame;
            self.window.set_title(&format!("genuary {} · frame {index} · seed {seed}{paused}", self.name));
        }
    }

    /// Show the artboard. Returns whether to keep redrawing.
    fn present(&mut self) -> bool {
        let texture = match self.surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(texture) | wgpu::CurrentSurfaceTexture::Suboptimal(texture) => texture,
            wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                self.surface.configure(&self.ctx.device, &self.surface_config);
                return true;
            }
            // Hidden: wait for `WindowEvent::Occluded(false)`.
            wgpu::CurrentSurfaceTexture::Occluded => return false,
            _ => return true,
        };
        let view = texture.texture.create_view(&Default::default());
        let mut encoder = self.ctx.device.create_command_encoder(&Default::default());
        let params = Params {
            rect: letterbox(self.ctx.config.size, [self.surface_config.width, self.surface_config.height]),
            gain: 1.0,
            overlay: self.overlay as u32,
            noise: self.ctx.frame.index,
            _pad: 0,
        };
        self.finish
            .draw(&self.ctx, &mut encoder, Out::Screen, &self.ctx.artboard.view, &view, params, true);
        self.ctx.queue.submit([encoder.finish()]);
        self.window.pre_present_notify();
        self.ctx.queue.present(texture);
        true
    }

    /// The artboard, full size, in 8 bits.
    #[cfg(not(target_arch = "wasm32"))]
    fn read(&self, source: &wgpu::TextureView, gain: f32) -> Vec<u8> {
        let [width, height] = self.ctx.config.size;
        let mut encoder = self.ctx.device.create_command_encoder(&Default::default());
        let params = Params {
            rect: [0.0, 0.0, width as f32, height as f32],
            gain,
            noise: self.ctx.frame.index,
            ..Default::default()
        };
        let target = &self.native.readback.target.view;
        self.finish.draw(&self.ctx, &mut encoder, Out::Still, source, target, params, true);
        self.ctx.queue.submit([encoder.finish()]);
        self.native.readback.read(&self.ctx.device, &self.ctx.queue)
    }

    /// `S`: a PNG of the artboard, in `out/`.
    #[cfg(not(target_arch = "wasm32"))]
    fn save_still(&mut self) {
        let pixels = self.read(&self.ctx.artboard.view, 1.0);
        let Frame { index, seed, .. } = self.ctx.frame;
        let path = format!("out/{}-seed{seed}-frame{index}.png", self.name);
        crate::record::save_still(path.as_ref(), self.ctx.config.size, &pixels);
    }

    /// One frame of the video. Returns whether there are more.
    #[cfg(not(target_arch = "wasm32"))]
    fn record_frame(&mut self) -> bool {
        let Some(recording) = &self.native.recording else {
            return false;
        };
        let (frames, blur) = (recording.frames, recording.blur);
        if self.ctx.frame.index >= frames {
            let recording = self.native.recording.take().unwrap();
            recording.video.finish();
            return false;
        }
        for k in 0..blur {
            // Exactly 1 / fps per frame, whatever the display does.
            let fps = self.ctx.config.fps;
            let time = (self.ctx.frame.index as f32 + SHUTTER * k as f32 / blur as f32) / fps;
            self.write_frame(time, 1.0 / fps / blur as f32);
            let mut encoder = self.ctx.device.create_command_encoder(&Default::default());
            self.sketch.update(&self.ctx, &mut encoder);
            self.sketch.render(&self.ctx, &mut encoder);
            if blur > 1 {
                let sum = &self.native.recording.as_ref().unwrap().sum.view;
                let [width, height] = self.ctx.config.size;
                let params = Params {
                    rect: [0.0, 0.0, width as f32, height as f32],
                    gain: 1.0,
                    ..Default::default()
                };
                self.finish
                    .draw(&self.ctx, &mut encoder, Out::Add, &self.ctx.artboard.view, sum, params, k == 0);
            }
            self.ctx.queue.submit([encoder.finish()]);
        }

        let recording = self.native.recording.as_ref().unwrap();
        let (source, gain) = if blur > 1 {
            (&recording.sum.view, 1.0 / blur as f32)
        } else {
            (&self.ctx.artboard.view, 1.0)
        };
        let pixels = self.read(source, gain);
        let index = self.ctx.frame.index;
        // The poster for the gallery and the page without WebGPU: the middle of the video.
        if index == frames / 2 {
            let path = format!("web/posters/{}.jpg", self.name);
            crate::record::save_still(path.as_ref(), self.ctx.config.size, &pixels);
        }
        self.native.recording.as_mut().unwrap().video.push(&pixels);
        self.window
            .set_title(&format!("genuary {} · recording {}/{frames}", self.name, index + 1));
        self.ctx.frame.index += 1;
        true
    }

    /// When a shader file changed, make the sketch again. If that fails, log it and keep
    /// the one that runs.
    #[cfg(not(target_arch = "wasm32"))]
    fn hot_reload(&mut self) {
        let watch = watch();
        if watch == self.native.watch {
            return;
        }
        self.native.watch = watch;

        self.ctx.failed.set(false);
        let scope = self.ctx.device.push_error_scope(wgpu::ErrorFilter::Validation);
        let sketch = S::new(&self.ctx);
        let error = pollster::block_on(scope.pop());
        if let Some(error) = error {
            log::error!("{error}");
        } else if !self.ctx.failed.get() {
            let old = std::mem::replace(&mut self.sketch, sketch);
            self.sketch.reloaded(&self.ctx, old);
            log::info!("reloaded");
        }
    }
}

/// Every `.wgsl` file, not just the ones in use: a failed reload may depend on a file that
/// the running shaders don't import yet.
#[cfg(not(target_arch = "wasm32"))]
fn watch() -> Vec<(String, Option<std::time::SystemTime>)> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    let mut files = Vec::new();
    for dir in ["shaders", "templates", "days"] {
        crate::shader::collect(root, dir.as_ref(), &mut files);
    }
    files.sort();
    files
        .into_iter()
        .map(|path| {
            let modified = std::fs::metadata(root.join(&path)).and_then(|file| file.modified());
            (path, modified.ok())
        })
        .collect()
}

//! The window, the input and the frame loop.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

use web_time::Instant;
use winit::application::ApplicationHandler;
use winit::event::{ElementState, KeyEvent, MouseButton, TouchPhase, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoop};
use winit::keyboard::{KeyCode, PhysicalKey};
use winit::window::{Window, WindowId};

use crate::clock::{Clock, Pace, Together};
use crate::finish::{letterbox, Finish, Out, Params};
use crate::gpu::{Gpu, SIZE};
use crate::scene::{Frame, Scene};
#[cfg(not(target_arch = "wasm32"))]
use crate::speaker::Speaker;
#[cfg(target_arch = "wasm32")]
use crate::web::Speaker;

/// Of a recording. Live, every display refresh is a frame.
pub const FPS: f32 = 60.0;

/// How to run a day.
#[derive(Clone, Debug)]
pub struct Options {
    pub seed: u32,
    /// Natively: record a video, without a window, instead of running live.
    pub record: Option<Record>,
}

#[derive(Clone, Debug)]
pub struct Record {
    /// By default one loop: `const LOOP` in the shader.
    pub seconds: Option<f32>,
    /// Sub-frames per frame, added up across the shutter: motion blur. 1 is none.
    pub blur: u32,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            seed: 1,
            record: None,
        }
    }
}

impl Default for Record {
    fn default() -> Self {
        Self {
            seconds: None,
            blur: 1,
        }
    }
}

/// Run a day (`07`) in a window, or record it.
pub fn run(day: &str, options: Options) {
    let future = start(day.to_string(), options);
    #[cfg(not(target_arch = "wasm32"))]
    pollster::block_on(future);
    #[cfg(target_arch = "wasm32")]
    wasm_bindgen_futures::spawn_local(future);
}

async fn start(day: String, options: Options) {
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

    let gpu = Gpu { device, queue };
    #[cfg(not(target_arch = "wasm32"))]
    if let Some(record) = &options.record {
        return crate::record::record(&gpu, &day, options.seed, record);
    }

    let event_loop = EventLoop::new().unwrap();
    #[allow(unused_mut)]
    let mut app = App {
        setup: Some((instance, adapter, gpu)),
        day,
        seed: options.seed,
        state: None,
    };
    #[cfg(not(target_arch = "wasm32"))]
    event_loop.run_app(&mut app).unwrap();
    #[cfg(target_arch = "wasm32")]
    winit::platform::web::EventLoopExtWebSys::spawn_app(event_loop, app);
}

struct App {
    /// The GPU, until the window exists.
    setup: Option<(wgpu::Instance, wgpu::Adapter, Gpu)>,
    day: String,
    seed: u32,
    state: Option<State>,
}

struct State {
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    config: wgpu::SurfaceConfiguration,
    gpu: Gpu,
    scene: Scene,
    artboard: wgpu::TextureView,
    finish: Finish,
    frame: Frame,
    /// Frames since the start.
    index: u32,
    clock: Clock,
    pace: Pace,
    /// The GPU is at work on a picture. Only one at a time: the sound would wait behind them all.
    busy: Arc<AtomicBool>,
    /// How long it worked on the last one: seconds, as the bits of an `f32`.
    work: Arc<AtomicU32>,
    speaker: Speaker,
    /// While it plays.
    playing: Option<Together>,
    /// Show what Instagram's grid crops away (`O`).
    overlay: bool,
    #[cfg(not(target_arch = "wasm32"))]
    native: Native,
}

/// What only runs natively: hot reload and stills.
#[cfg(not(target_arch = "wasm32"))]
struct Native {
    day: String,
    /// Every shader file, and when it last changed.
    watch: Vec<(String, Option<std::time::SystemTime>)>,
}

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        let Some((instance, adapter, gpu)) = self.setup.take() else {
            return;
        };

        #[allow(unused_mut)]
        let mut attributes =
            Window::default_attributes().with_title(format!("genuary {}", self.day));
        #[cfg(not(target_arch = "wasm32"))]
        {
            attributes = attributes
                .with_inner_size(winit::dpi::LogicalSize::new(800, 800 * SIZE[1] / SIZE[0]));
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
        let config = wgpu::SurfaceConfiguration {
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
        surface.configure(&gpu.device, &config);

        let pace = Pace::new();
        let size = pace.size([config.width, config.height]);
        let scene = Scene::new(&gpu, &self.day, size).unwrap_or_else(|error| panic!("{error}"));
        #[cfg(not(target_arch = "wasm32"))]
        let native = Native {
            day: self.day.clone(),
            watch: watch(),
        };

        #[allow(unused_mut)]
        let mut speaker = Speaker::default();
        // A browser wants a click first.
        #[cfg(not(target_arch = "wasm32"))]
        if scene.has_sound() {
            speaker.toggle();
        }

        window.request_redraw();
        self.state = Some(State {
            artboard: gpu.artboard(size),
            finish: Finish::new(&gpu, format),
            frame: Frame::new(self.seed, size),
            index: 0,
            clock: Clock::new(FPS),
            pace,
            busy: Default::default(),
            work: Default::default(),
            speaker,
            playing: None,
            overlay: false,
            window,
            surface,
            config,
            gpu,
            scene,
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
                state.config.width = size.width.max(1);
                state.config.height = size.height.max(1);
                state.surface.configure(&state.gpu.device, &state.config);
                state.window.request_redraw();
            }
            WindowEvent::Occluded(false) => state.window.request_redraw(),
            WindowEvent::CursorMoved { position, .. } => state.point(position),
            WindowEvent::CursorLeft { .. } => state.frame.pointer = [-1.0; 2],
            WindowEvent::MouseInput {
                state: button,
                button: MouseButton::Left,
                ..
            } => state.press(button == ElementState::Pressed),
            WindowEvent::Touch(touch) => {
                state.point(touch.location);
                state.press(matches!(
                    touch.phase,
                    TouchPhase::Started | TouchPhase::Moved
                ));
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
                if !state.live() || state.present() {
                    state.window.request_redraw();
                }
            }
            _ => {}
        }
    }
}

impl State {
    fn key(&mut self, key: KeyCode, #[allow(unused)] event_loop: &ActiveEventLoop) {
        match key {
            KeyCode::Space => self.clock.paused = !self.clock.paused,
            KeyCode::Period => {
                self.clock.paused = true;
                self.clock.step = true;
            }
            KeyCode::Digit0 => {
                self.index = 0;
                self.frame.time = 0.0;
                self.frame.clicks = 0;
                self.playing = None;
            }
            KeyCode::KeyM => self.speaker.toggle(),
            KeyCode::KeyN => {
                self.frame.seed = self
                    .frame
                    .seed
                    .wrapping_mul(747796405)
                    .wrapping_add(2891336453)
                    >> 12;
                #[cfg(target_arch = "wasm32")]
                crate::web::show_seed(self.frame.seed);
            }
            KeyCode::KeyO => self.overlay = !self.overlay,
            #[cfg(not(target_arch = "wasm32"))]
            KeyCode::KeyS => self.save_poster(),
            #[cfg(not(target_arch = "wasm32"))]
            KeyCode::Escape => event_loop.exit(),
            _ => {}
        }
    }

    /// The pointer is at `position` in the window.
    fn point(&mut self, position: winit::dpi::PhysicalPosition<f64>) {
        let [x, y, w, h] = letterbox([self.config.width, self.config.height]);
        self.frame.pointer = [
            (position.x as f32 - x) / w * self.frame.size[0],
            (position.y as f32 - y) / h * self.frame.size[1],
        ];
    }

    fn press(&mut self, down: bool) {
        self.frame.clicks += (down && self.frame.down == 0) as u32;
        self.frame.down = down as u32;
    }

    /// Keep some sound ready.
    fn sing(&mut self) {
        if !self.scene.has_sound() || !self.speaker.on() || self.clock.paused {
            self.playing = None;
            return;
        }
        let now = self.speaker.now().ceil();
        // From the start, or after a gap: go on where the picture is.
        let mut playing = match self.playing {
            Some(playing) if playing.next >= now => playing,
            _ => Together::start(now, self.frame.time),
        };
        let next = playing.next;
        let block = playing.block(now, self.frame.time, self.clock.waited());
        self.playing = Some(playing);
        if block.count == 0 {
            return;
        }
        let play = self.speaker.player();
        self.scene
            .listen(&self.gpu, &self.frame, block, move |samples| {
                play(next, samples)
            });
    }

    /// Draw the next frame, as much later as the last one took, unless paused. Returns whether
    /// there is something to show: not while the GPU is still at work on the last.
    fn live(&mut self) -> bool {
        #[cfg(not(target_arch = "wasm32"))]
        self.hot_reload();
        self.gpu.device.poll(wgpu::PollType::Poll).ok();
        self.sing();
        if self.busy.load(Ordering::Relaxed) {
            // Nothing waits for the screen now. A browser does that by itself.
            #[cfg(not(target_arch = "wasm32"))]
            std::thread::sleep(std::time::Duration::from_millis(1));
            return false;
        }
        let Some(mut dt) = self.clock.tick() else {
            return true;
        };
        self.pace
            .frame(dt, f32::from_bits(self.work.load(Ordering::Relaxed)));
        self.fit();
        if let Some(playing) = self.playing {
            dt = playing.drift(self.speaker.now(), self.frame.time, dt);
        }
        self.frame.time = if self.index == 0 {
            0.0
        } else {
            self.frame.time + dt
        };
        self.scene.draw(&self.gpu, &self.frame, &self.artboard);
        self.index += 1;

        #[cfg(not(target_arch = "wasm32"))]
        if self.index % 15 == 0 {
            let Frame { time, seed, .. } = self.frame;
            let ms = 1000.0 * dt;
            self.window.set_title(&format!(
                "genuary {} · {time:.1} s · {ms:.0} ms · seed {seed}",
                self.native.day
            ));
        }
        true
    }

    /// Draw as many pixels as the window shows and the device can manage.
    fn fit(&mut self) {
        let size = self.pace.size([self.config.width, self.config.height]);
        let [width, height] = size.map(|side| side as f32);
        if self.frame.size == [width, height] {
            return;
        }
        let scale = width / self.frame.size[0];
        self.frame.pointer = self.frame.pointer.map(|p| p * scale);
        self.frame.size = [width, height];
        self.artboard = self.gpu.artboard(size);
        self.scene.resize(&self.gpu, size);
        log::info!("drawing {width} × {height}");
    }

    /// Show the artboard. Returns whether to keep redrawing.
    fn present(&mut self) -> bool {
        let texture = match self.surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(texture)
            | wgpu::CurrentSurfaceTexture::Suboptimal(texture) => texture,
            wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                self.surface.configure(&self.gpu.device, &self.config);
                return true;
            }
            // Hidden: wait for `WindowEvent::Occluded(false)`.
            wgpu::CurrentSurfaceTexture::Occluded => return false,
            _ => return true,
        };
        let view = texture.texture.create_view(&Default::default());
        let params = Params {
            rect: letterbox([self.config.width, self.config.height]),
            overlay: self.overlay as u32,
            noise: self.index,
            ..Default::default()
        };
        self.finish
            .draw(&self.gpu, Out::Screen, &self.artboard, &view, params);
        self.busy.store(true, Ordering::Relaxed);
        let (busy, work, start) = (self.busy.clone(), self.work.clone(), Instant::now());
        self.gpu.queue.on_submitted_work_done(move || {
            work.store(start.elapsed().as_secs_f32().to_bits(), Ordering::Relaxed);
            busy.store(false, Ordering::Relaxed);
        });
        self.window.pre_present_notify();
        self.gpu.queue.present(texture);
        true
    }

    /// `S`: this picture, at full size, as the poster for the gallery and for browsers without WebGPU.
    #[cfg(not(target_arch = "wasm32"))]
    fn save_poster(&mut self) {
        let path = format!("web/posters/{}.jpg", self.native.day);
        let scale = SIZE[0] as f32 / self.frame.size[0];
        let frame = Frame {
            size: SIZE.map(|side| side as f32),
            pointer: self.frame.pointer.map(|p| p * scale),
            ..self.frame
        };
        self.scene.resize(&self.gpu, SIZE);
        let pixels = crate::record::Stills::new(&self.gpu).render(&self.gpu, &self.scene, frame, 1);
        self.scene
            .resize(&self.gpu, self.frame.size.map(|side| side as u32));
        crate::record::save_still(path.as_ref(), &pixels);
    }

    /// When a shader file changed, make the scene again. If that fails, log it and keep
    /// the one that runs.
    #[cfg(not(target_arch = "wasm32"))]
    fn hot_reload(&mut self) {
        let watch = watch();
        if watch == self.native.watch {
            return;
        }
        self.native.watch = watch;

        let scope = self
            .gpu
            .device
            .push_error_scope(wgpu::ErrorFilter::Validation);
        let size = self.frame.size.map(|side| side as u32);
        let scene = Scene::new(&self.gpu, &self.native.day, size);
        match (scene, pollster::block_on(scope.pop())) {
            (Ok(scene), None) => {
                // It remembers nothing yet: no click may look new to it.
                self.scene = scene;
                self.frame.clicks = 0;
                log::info!("reloaded");
            }
            (Err(error), _) => log::error!("{error}"),
            (_, Some(error)) => log::error!("{error}"),
        }
    }
}

/// Every `.wgsl` file, not just the ones in use: a failed reload may depend on a file that
/// the running shaders don't import yet.
#[cfg(not(target_arch = "wasm32"))]
fn watch() -> Vec<(String, Option<std::time::SystemTime>)> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    let mut files = Vec::new();
    for dir in ["shaders", "days"] {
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
